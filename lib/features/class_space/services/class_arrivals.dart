import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../../core/services/notification_service.dart';
import '../data/class_models.dart';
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

  /// Its own id: new subjects to pick are a question, and must not replace
  /// the news of lectures that arrived.
  static const _offersId = 0x7B000004;

  /// The class has new subjects to pick: the start of a semester, usually.
  static Future<void> tellOffers(
    List<ClassOffer> offers, {
    required NotificationService notifications,
  }) async {
    if (offers.isEmpty) return;
    try {
      await notifications.plugin.show(
        id: _offersId,
        title: offersTitle(offers),
        body: offersBody(offers),
        notificationDetails: const NotificationDetails(
          android: NotificationService.classNews,
          iOS: DarwinNotificationDetails(),
        ),
        payload: PushService.offersPayload,
      );
    } catch (e) {
      debugPrint('ClassArrivals: could not post the notification ($e)');
    }
  }

  /// "BCS-7A has 6 new subjects".
  @visibleForTesting
  static String offersTitle(List<ClassOffer> offers) {
    final classes = {for (final o in offers) o.className};
    final n = offers.length;
    final what = '$n new ${n == 1 ? 'subject' : 'subjects'}';
    return classes.length == 1
        ? '${classes.first} has $what'
        : 'Your classes have $what';
  }

  /// Which ones, and that there is no waiting.
  @visibleForTesting
  static String offersBody(List<ClassOffer> offers) {
    final names = [for (final o in offers) o.name];
    final list = switch (names.length) {
      1 => names.first,
      2 => '${names[0]} and ${names[1]}',
      3 => '${names[0]}, ${names[1]} and ${names[2]}',
      _ => '${names[0]}, ${names[1]} and ${names.length - 2} more',
    };
    return '$list. Pick yours and you are in straight away.';
  }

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
          android: NotificationService.classNews,
          iOS: DarwinNotificationDetails(),
        ),
        payload: payloadFor(arrived),
      );
    } catch (e) {
      debugPrint('ClassArrivals: could not post the notification ($e)');
    }
  }

  /// Where tapping it goes: the tasks when there is something to do, and
  /// otherwise Home, which is where the class's news is.
  @visibleForTesting
  static String payloadFor(Populated a) =>
      a.work > 0 && a.lectures == 0 && a.work == a.posts
      ? PushService.classPayload
      : PushService.newsPayload;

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

    final where = a.lectures > 0 && a.work > 0
        ? 'In your subjects and your tasks.'
        : a.lectures > 0
        ? 'In your subjects, ready to go over.'
        : a.posts > 0 && a.work == a.posts
        ? 'In your tasks and your calendar.'
        : a.posts > 0
        ? 'Open Lecto to read it.'
        : 'Your timetable and reminders are set up.';

    return thanks == null ? where : '$thanks $where';
  }
}
