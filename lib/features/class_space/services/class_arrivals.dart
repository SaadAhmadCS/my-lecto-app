import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../../core/services/notification_service.dart';
import '../data/class_populator.dart';
import 'push_service.dart';

/// Telling somebody what their class put in their app.
///
/// The populator works silently, which is the point — but silence is also how
/// somebody never notices that four lectures and two deadlines arrived while
/// they were asleep. One notification, naming who did the work, because doing
/// it for the class is otherwise completely invisible.
class ClassArrivals {
  const ClassArrivals._();

  /// Android notification id, kept apart from the recording and study ones.
  static const _id = 0x7B000003;

  static Future<void> tell(
    Populated arrived, {
    required NotificationService notifications,
  }) async {
    if (!arrived.anything) return;
    try {
      await notifications.plugin.show(
        id: _id,
        title: titleFor(arrived),
        body: bodyFor(arrived),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'lecto_class',
            'Your class',
            channelDescription:
                'Lectures and deadlines your class shared with you',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        payload: PushService.classPayload,
      );
    } catch (e) {
      debugPrint('ClassArrivals: could not post the notification ($e)');
    }
  }

  /// "3 lectures from your class" — what turned up.
  @visibleForTesting
  static String titleFor(Populated a) {
    final parts = <String>[];
    if (a.lectures > 0) {
      parts.add('${a.lectures} ${a.lectures == 1 ? 'lecture' : 'lectures'}');
    }
    if (a.posts > 0) {
      parts.add(
        '${a.posts} ${a.posts == 1 ? 'announcement' : 'announcements'}',
      );
    }
    // Only subjects arrived: a CR has just approved them, which is the thing
    // they have been waiting for and deserves saying first.
    if (parts.isEmpty) {
      return a.subjects == 1
          ? 'You are in — 1 subject added'
          : 'You are in — ${a.subjects} subjects added';
    }
    return '${parts.join(' and ')} from your class';
  }

  /// Who to thank, and where it went.
  @visibleForTesting
  static String bodyFor(Populated a) {
    final who = a.names.where((n) => n.trim().isNotEmpty).toList();
    final thanks = switch (who.length) {
      0 => null,
      1 => 'Thanks to ${who.first}.',
      2 => 'Thanks to ${who[0]} and ${who[1]}.',
      _ => 'Thanks to ${who[0]}, ${who[1]} and ${who.length - 2} others.',
    };

    final where = a.lectures > 0 && a.posts > 0
        ? 'In your subjects and your tasks.'
        : a.lectures > 0
        ? 'In your subjects, ready to go over.'
        : a.posts > 0
        ? 'In your tasks and your calendar.'
        : 'Your timetable and reminders are set up.';

    return thanks == null ? where : '$thanks $where';
  }
}
