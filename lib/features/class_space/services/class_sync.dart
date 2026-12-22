import 'dart:async';

import '../../../core/services/notification_service.dart';
import '../../../core/utils/local_changes.dart';
import '../../timetable/services/class_reminder_service.dart';
import '../data/class_offers.dart';
import '../data/class_populator.dart';
import '../data/enrolment_store.dart';
import 'class_arrivals.dart';
import 'push_service.dart';

/// Keeping this phone up to date with its class.
///
/// One way in, whoever is asking: the app opening, coming back to the front,
/// a list being pulled down, a push arriving, a class being joined. The class
/// used to be read only when the app started from nothing, and Android keeps
/// an app alive for days — so an assignment posted on Monday could sit unseen
/// until somebody happened to restart their phone.
class ClassSync {
  ClassSync({
    required NotificationService notifications,
    required ClassReminderService reminders,
  }) : _notifications = notifications,
       _reminders = reminders,
       _push = PushService(notifications: notifications);

  final NotificationService _notifications;
  final ClassReminderService _reminders;
  final PushService _push;

  /// How long an answer stays good while the app is being opened and closed.
  static const _fresh = Duration(minutes: 10);

  /// Sooner for somebody waiting to be let in. Their CR has just told them
  /// "done", and they are opening the app to look.
  static const _freshWhileWaiting = Duration(seconds: 45);

  DateTime? _askedAt;

  /// Bring this phone up to date. [tell] says what arrived in a notification,
  /// for when nobody is looking at the list it arrived in.
  Future<Populated> run({bool tell = false}) async {
    if (!EnrolmentStore.hasAnyClass) return const Populated();

    final got = await const ClassPopulator().run();
    if (got.reached) _askedAt = DateTime.now();

    if (got.changed) {
      LocalChanges.bump();
      // A class that moved has to move its reminder too.
      await _reminders.reschedule();
    }
    if (tell && got.anything) {
      await ClassArrivals.tell(got, notifications: _notifications);
    }
    // New subjects in their class, which Home and Your class offer. Said in a
    // notification only when nobody is looking at the app.
    if (got.reached) {
      final offered = await ClassOffers.untold();
      if (offered.isNotEmpty) {
        LocalChanges.bump();
        if (tell) {
          await ClassArrivals.tellOffers(
            offered,
            notifications: _notifications,
          );
        }
      }
    }
    // After the first sync rather than before it, so the question "may Lecto
    // send you notifications?" comes once there is something to notify about.
    if (got.reached) unawaited(_push.start(onPosted: run));
    return got;
  }

  /// The same, unless it was only just done.
  Future<void> runIfStale() async {
    final asked = _askedAt;
    final patience = EnrolmentStore.waiting.isEmpty
        ? _fresh
        : _freshWhileWaiting;
    if (asked != null && DateTime.now().difference(asked) < patience) return;
    await run();
  }

  /// The student left a subject, and with it perhaps the last of the class.
  Future<void> left() async {
    LocalChanges.bump();
    await _reminders.reschedule();
    if (!EnrolmentStore.hasAnyClass) await PushService.forget();
  }
}
