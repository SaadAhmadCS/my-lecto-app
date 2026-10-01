import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/services/notification_service.dart';
import '../../timetable/data/timetable_dao.dart';
import '../data/study_backlog.dart';
import '../data/study_plan.dart';

/// Reminds you to go over the day's lectures before they pile up.
///
/// The hard part of a term is not the recording, it is that four lectures a
/// week quietly become forty by the time an exam is announced. This sets two
/// notifications a day: one when the study time you planned begins, and one
/// late nudge if the day's lectures are still sitting there.
///
/// What each one *says* is built from the backlog at the moment it is
/// scheduled, so it names the subjects rather than asking for "two hours".
/// Everything is rescheduled whenever the app comes to the front, which is
/// how the wording stays close to the truth.
class StudyReminderService {
  StudyReminderService({
    required NotificationService notifications,
    required TimetableDao timetable,
  }) : _notifications = notifications,
       _timetable = timetable;

  final NotificationService _notifications;
  final TimetableDao _timetable;

  /// Tapping a study reminder opens the lectures list.
  static const payload = 'study';

  /// Clear of the class reminders' block.
  static const _idBlock = 0x7C000000;

  /// How many days ahead to lay out. A week is plenty, and the app is opened
  /// most days, which refreshes them.
  static const _daysAhead = 7;

  static const _channel = AndroidNotificationDetails(
    'lecto_study',
    'Study time',
    channelDescription: 'A nudge to go over the day\'s lectures',
    importance: Importance.high,
    priority: Priority.high,
    category: AndroidNotificationCategory.reminder,
  );

  FlutterLocalNotificationsPlugin get _plugin => _notifications.plugin;

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  /// Which weekdays have a class in the timetable. 1 = Monday.
  Future<Set<int>> classDays() async {
    final slots = await _timetable.list();
    return {for (final slot in slots) slot.weekday};
  }

  /// The wording for a day's opening nudge.
  ///
  /// Pure so it can be tested: the phone is not involved in deciding what a
  /// reminder should say.
  @visibleForTesting
  static (String title, String body) wordingFor({
    required StudyPlan plan,
    required bool hasClasses,
    required StudyBacklog backlog,
  }) {
    final minutes = plan.minutesFor(hasClasses: hasClasses);
    final planned = StudyPlan.say(minutes);

    if (backlog.isEmpty) {
      return (
        hasClasses ? 'Study time — $planned' : 'A free day — $planned planned',
        'Nothing is waiting. Read ahead, or take it back.',
      );
    }

    final title = backlog.today.isNotEmpty && backlog.earlier.isEmpty
        ? 'Go over today before it piles up'
        : 'Catching up — $planned today';

    return (title, '${backlog.line} · $planned planned');
  }

  /// The opening nudge for a day that has not happened yet.
  ///
  /// [wordingFor] names the lectures actually waiting, which is only true of
  /// the day it was built on. Sent three days later it would claim a lecture
  /// that never happened, so a future day states the plan and nothing more.
  @visibleForTesting
  static (String title, String body) standingWording({
    required StudyPlan plan,
    required bool hasClasses,
  }) {
    final planned = StudyPlan.say(plan.minutesFor(hasClasses: hasClasses));
    return hasClasses
        ? (
            'Study time — $planned',
            'Go over today\'s lectures before they pile up',
          )
        : (
            'A free day — $planned planned',
            'A good stretch for whatever is still waiting',
          );
  }

  /// The wording for tonight's late nudge, or null when there is nothing to say.
  @visibleForTesting
  static (String title, String body)? catchUpWording(StudyBacklog backlog) {
    if (backlog.isEmpty) return null;
    if (backlog.today.isEmpty) return null; // only today's is urgent tonight

    final count = backlog.today.length;
    return (
      'Today\'s ${count == 1 ? 'lecture' : '$count lectures'} still unread',
      '${backlog.line} · twenty minutes now beats an hour on Sunday',
    );
  }

  /// The late nudge for a day that has not happened yet.
  ///
  /// What will be waiting next Thursday night cannot be known now, so this
  /// asks rather than claims. Opening the app on the day replaces it with
  /// [catchUpWording], which names the actual lectures.
  @visibleForTesting
  static (String title, String body) standingCatchUp() => (
    'Before the day closes',
    'Go over today\'s lectures — twenty minutes now beats an hour on Sunday',
  );

  /// Rebuild every study reminder from the plan and what is waiting.
  Future<void> reschedule({DateTime? from}) async {
    try {
      await _ensureTimeZone();
      await _cancelMine();

      final plan = await StudyPlanStore.read();
      if (!plan.enabled) return;

      final backlog = await StudyBacklog.read();
      final days = await classDays();
      final mode = await _canBeExact()
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle;
      final now = from ?? DateTime.now();

      for (var ahead = 0; ahead < _daysAhead; ahead++) {
        final day = DateTime(now.year, now.month, now.day + ahead);
        final hasClasses = days.contains(day.weekday);
        final start = plan.startFor(hasClasses: hasClasses);

        final at = DateTime(
          day.year,
          day.month,
          day.day,
          start.hour,
          start.minute,
        );
        if (at.isAfter(now)) {
          final (title, body) = ahead == 0
              ? wordingFor(plan: plan, hasClasses: hasClasses, backlog: backlog)
              : standingWording(plan: plan, hasClasses: hasClasses);
          await _schedule(_idBlock + ahead * 2, title, body, at, mode);
        }

        if (!plan.catchUp) continue;
        final late = DateTime(day.year, day.month, day.day, plan.catchUpHour);
        if (!late.isAfter(now)) continue;

        // Tonight's nudge can name what is actually waiting. A later one
        // cannot, so it is only set for a day with classes — there will be
        // something to go over — and it asks instead of claiming.
        final words = ahead == 0
            ? catchUpWording(backlog)
            : (hasClasses ? standingCatchUp() : null);
        if (words == null) continue;

        await _schedule(
          _idBlock + ahead * 2 + 1,
          words.$1,
          words.$2,
          late,
          mode,
        );
      }
    } catch (e, stack) {
      debugPrint('StudyReminderService: could not schedule: $e\n$stack');
    }
  }

  Future<void> _schedule(
    int id,
    String title,
    String body,
    DateTime at,
    AndroidScheduleMode mode,
  ) async {
    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: tz.TZDateTime.from(at, tz.local),
      notificationDetails: const NotificationDetails(
        android: _channel,
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: mode,
      payload: payload,
    );
  }

  Future<void> _cancelMine() async {
    for (final pending in await _plugin.pendingNotificationRequests()) {
      if (pending.payload == payload) await _plugin.cancel(id: pending.id);
    }
  }

  bool _timeZoneReady = false;

  Future<void> _ensureTimeZone() async {
    if (_timeZoneReady) return;
    tzdata.initializeTimeZones();
    try {
      final zone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(zone.identifier));
    } catch (e) {
      debugPrint('StudyReminderService: local time zone unknown ($e)');
    }
    _timeZoneReady = true;
  }

  Future<bool> _canBeExact() async {
    try {
      return await _android?.canScheduleExactNotifications() ?? true;
    } catch (_) {
      return true;
    }
  }
}
