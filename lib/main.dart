import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'core/di/service_locator.dart';
import 'core/errors/app_error_handler.dart';
import 'core/permissions/permission_service.dart';
import 'core/routes/app_router.dart';
import 'core/services/foreground_recording_service.dart';
import 'core/services/notification_service.dart';
import 'core/telemetry/data_consent.dart';
import 'core/telemetry/telemetry.dart';
import 'core/telemetry/crash_reporting.dart';
import 'core/telemetry/daily_report.dart';
import 'features/class_space/data/class_server.dart';
import 'features/class_space/data/class_populator.dart';
import 'features/class_space/data/enrolment_store.dart';
import 'features/class_space/services/class_arrivals.dart';
import 'features/class_space/services/push_service.dart';
import 'core/telemetry/telemetry_events.dart';
import 'features/onboarding/data/onboarding_state.dart';
import 'core/theme/app_theme.dart';
import 'core/update/update_checker.dart';
import 'core/update/update_prompt.dart';
import 'features/recording/data/local/recording_dao.dart';
import 'features/recording/data/local/recording_feed.dart';
import 'features/recording/data/services/audio_recorder_service.dart';
import 'features/recording/data/services/photo_capture_service.dart';
import 'features/recording/data/services/recording_recovery_service.dart';
import 'features/recording/data/services/storage_monitor_service.dart';
import 'features/recording/presentation/bloc/recording_bloc.dart';
import 'features/recording/presentation/widgets/recording_mini_bar.dart';
import 'features/subjects/data/subject_dao.dart';
import 'features/timetable/data/timetable_dao.dart';
import 'features/study_time/services/study_reminder_service.dart';
import 'features/timetable/services/class_reminder_service.dart';
import 'shared/widgets/launch_intro.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppErrorHandler.install();

  ForegroundRecordingService.init();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  await initServiceLocator();

  // Read before anything can record: until this returns, the cached answer is
  // a refusal, which is the safe direction to be wrong in.
  await DataConsentStore.read();

  // Which subjects this phone is enrolled in, if any. Read before the first
  // frame because the app is drawn differently either way; the server it
  // talks to is started later, and only for somebody who has a class.
  await EnrolmentStore.read();

  // First run goes through onboarding, which is where the microphone, the
  // reminders and the consent question are explained before being asked for.
  // After that the app opens on Home and never asks again.
  final firstRun = !await OnboardingState.isDone();
  final router = AppRouter.router(
    initialLocation: firstRun ? AppRoutes.onboarding : AppRoutes.home,
  );

  // Notification taps: a recording ID opens that recording; a class
  // reminder starts recording in that class; the end nudge opens the
  // recorder.
  final notifications = sl<NotificationService>();
  void handleTap(String payload) => _handleNotificationTap(router, payload);
  notifications.onTapped = handleTap;

  // Opened by tapping a notification: that tap is a request — "record my
  // class" — so skip the intro rather than make it wait.
  final launchPayload = await notifications.launchPayload();

  // The mascot says hello on every launch — except when the app was opened by
  // tapping a notification, because that tap is a request to record a lecture
  // that has already started. A tap also cuts the animation short.
  final showIntro = launchPayload == null && !firstRun;

  // Sentry wraps the app so a crash during a build is caught too. With no
  // DSN or no consent this just calls runApp and Sentry never starts.
  await CrashReporting.start(
    runApp: () async =>
        runApp(MyLectoApp(router: router, showIntro: showIntro)),
  );

  // Everything from here needs no frame of its own and must not compete with
  // the first one. Ten futures started at once is why the app felt slow to
  // open: none of them is slow, but together they hold the thread the app is
  // trying to draw on.
  WidgetsBinding.instance.addPostFrameCallback((_) => _afterFirstFrame());

  if (launchPayload != null) {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => handleTap(launchPayload),
    );
  }
}

/// Look for a newer build and offer it, well after the app is usable.
Future<void> _offerUpdate() async {
  await Future<void>.delayed(const Duration(seconds: 6));
  final update = await UpdateChecker().check();
  if (update == null) return;

  final context = AppRouter.navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  await UpdatePrompt.offer(context, update);
}

/// Work that starts once the app is on screen.
///
/// Ordered by what the person would miss first: a recording that was cut off
/// mid-lecture, then the class, then the housekeeping.
Future<void> _afterFirstFrame() async {
  final notifications = sl<NotificationService>();

  unawaited(_recoverInterruptedRecordings());

  // Reminders are rebuilt at every launch, so they track the timetable and
  // the time zone even if something cleared them.
  unawaited(sl<ClassReminderService>().reschedule());
  // The study nudges name what is waiting, so they are rebuilt each launch
  // rather than left to go stale.
  unawaited(sl<StudyReminderService>().reschedule());

  // All of these no-op unless this build has somewhere to send and the person
  // has said yes.
  unawaited(Telemetry.i.markDayActive());
  unawaited(Telemetry.i.record(Ev.appOpened, {'cold': true}));
  unawaited(Telemetry.i.flush());

  // Nothing here runs for somebody who is not in a class, which is most
  // people who install Lecto — including starting the server at all.
  if (EnrolmentStore.hasAnyClass) {
    unawaited(
      ClassServer.init().then((_) async {
        // The class fills the app in: approvals, the timetable, and whatever
        // was published overnight. Not a push — it happens on opening — but
        // it is what makes a deadline visible rather than stumbled on.
        final arrived = await const ClassPopulator().run();
        if (arrived.anything) {
          await ClassArrivals.tell(arrived, notifications: notifications);
        }
        await PushService(notifications: notifications).start();
      }),
    );
  }

  // A sideloaded app has no store to tell anyone a fix exists, so it asks.
  // Once a day at most, and once per version.
  unawaited(_offerUpdate());

  // Yesterday's classes and what has piled up — the two things that can only
  // be known by looking back. Once a day, and last, so a phone that is
  // briefly online sends what it already had first.
  unawaited(
    Future<void>.delayed(
      const Duration(seconds: 3),
      () => DailyReport.run(timetable: sl<TimetableDao>()),
    ),
  );
}

void _handleNotificationTap(GoRouter router, String payload) {
  if (payload == PushService.classPayload) {
    // There is no class feed to open. What a CR posts lands in Tasks, which
    // is where somebody who tapped "Assignment 3 — due Monday" expects to be.
    router.go(AppRoutes.tasks);
  } else if (payload == StudyReminderService.payload) {
    // "Go over today" — the lectures list is where that starts.
    unawaited(Telemetry.i.record(Ev.studyReminderTapped));
    router.push(AppRoutes.transcripts);
  } else if (payload == ClassReminderService.recorderPayload) {
    router.push(AppRoutes.record);
  } else if (payload.startsWith(ClassReminderService.classPayloadPrefix)) {
    // Tapping a class reminder is the strongest signal that a reminder
    // worked; the absence of it against a fired reminder is question 1.
    unawaited(Telemetry.i.record(Ev.classReminderTapped));
    unawaited(
      _startClass(
        router,
        payload.substring(ClassReminderService.classPayloadPrefix.length),
      ),
    );
  } else {
    router.push('/recording/$payload');
  }
}

/// Tapping a class reminder means "I am in class": record it, in its subject.
///
/// Already recording, or the class has since been deleted, and it just
/// opens the recorder.
Future<void> _startClass(GoRouter router, String slotId) async {
  final slot = await sl<TimetableDao>().get(slotId);
  final context = AppRouter.navigatorKey.currentContext;
  final busy =
      context != null &&
      context.mounted &&
      context.read<RecordingBloc>().isActive;

  if (slot == null || busy) {
    router.push(AppRoutes.record);
  } else {
    router.push('${AppRoutes.record}?subjectId=${slot.subjectId}&start=1');
  }
}

/// Finish recordings cut off by an app kill or crash, and tell the user.
Future<void> _recoverInterruptedRecordings() async {
  try {
    final recovered = await sl<RecordingRecoveryService>().recoverInterrupted();
    if (recovered.isEmpty) return;

    final notifications = sl<NotificationService>();
    await notifications.requestPermissionIfNeeded();
    for (final recording in recovered) {
      final minutes = recording.duration.inMinutes;
      await notifications.showRecordingUpdate(
        recordingId: recording.recordingId,
        title: 'Recording saved: ${recording.title}',
        body:
            'The app closed while recording. '
            '${minutes < 1 ? 'Less than a minute' : '$minutes min'} of audio '
            'was saved'
            '${recording.lostEnd ? '; the last part before it closed could not be saved.' : '.'}',
      );
    }
  } catch (e, stack) {
    AppErrorHandler.report(e, stack, context: 'recording recovery');
  }
}

/// Root application widget.
class MyLectoApp extends StatelessWidget {
  final GoRouter router;

  /// Play the launch intro over the first screen.
  final bool showIntro;

  const MyLectoApp({super.key, required this.router, this.showIntro = true});

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<PermissionService>.value(
          value: sl<PermissionService>(),
        ),
        RepositoryProvider<StorageMonitorService>.value(
          value: sl<StorageMonitorService>(),
        ),
        RepositoryProvider<AudioRecorderService>.value(
          value: sl<AudioRecorderService>(),
        ),
        RepositoryProvider<PhotoCaptureService>.value(
          value: sl<PhotoCaptureService>(),
        ),
        RepositoryProvider<RecordingDao>.value(value: sl<RecordingDao>()),
        RepositoryProvider<SubjectDao>.value(value: sl<SubjectDao>()),
        RepositoryProvider<RecordingFeed>.value(value: sl<RecordingFeed>()),
        RepositoryProvider<TimetableDao>.value(value: sl<TimetableDao>()),
        RepositoryProvider<ClassReminderService>.value(
          value: sl<ClassReminderService>(),
        ),
      ],
      // One recorder for the whole app, so a recording keeps going while you
      // move around instead of being tied to the recording screen.
      child: BlocProvider<RecordingBloc>(
        create: (context) => RecordingBloc(
          recorderService: context.read(),
          storageMonitor: context.read(),
          photoService: context.read(),
          permissionService: context.read(),
          recordingDao: context.read(),
        ),
        child: MaterialApp.router(
          title: 'My Lecto',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeMode.light,
          routerConfig: router,
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            // The phone's font size is followed, up to the point the layouts
            // were designed and tested for. Past 1.3 a card's heading eats
            // the room its own content needs, and text starts being clipped
            // mid-word — worse for the person who set a large font than
            // simply holding at the largest size that still reads properly.
            minScaleFactor: 0.85,
            maxScaleFactor: 1.3,
            child: Stack(
              children: [
                if (child != null) Positioned.fill(child: child),
                RecordingMiniBar(router: router),
                if (showIntro) const Positioned.fill(child: LaunchIntro()),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
