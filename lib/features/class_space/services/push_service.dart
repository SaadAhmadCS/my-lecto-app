import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../../core/config/app_config.dart';
import '../../../core/services/notification_service.dart';
import '../data/class_server.dart';
import '../data/enrolment_store.dart';

/// Push, so "class cancelled, starting now" reaches a pocket.
///
/// Everything else in the class feature is checked when somebody opens the
/// app. That is fine for a deadline three days out and useless for a lecture
/// moved this morning, which is the only reason this exists.
///
/// Only a post the CR marked urgent is pushed. Pushing everything would train
/// the class to mute Lecto — and then the one message that mattered is the one
/// nobody sees, which is exactly the WhatsApp problem the app is here to fix.
class PushService {
  const PushService({required this.notifications});

  final NotificationService notifications;

  static bool _firebase = false;
  static bool _listening = false;
  static Future<void>? _starting;

  /// Handles a push that was tapped; set once the router exists.
  static void Function(String payload)? onTapped;

  /// Start Firebase, ask for permission, and tell the server where to reach
  /// this phone. [onPosted] runs when a push says something new is waiting.
  ///
  /// Does nothing at all until somebody has joined a class: an app nobody has
  /// pointed at a section has nothing to be pushed about, and registering a
  /// token before then would be collecting a device id for no reason.
  ///
  /// Safe to call as often as anybody likes; it is called after every sync.
  Future<void> start({Future<Object?> Function()? onPosted}) =>
      _starting ??= _start(onPosted).whenComplete(() => _starting = null);

  Future<void> _start(Future<Object?> Function()? onPosted) async {
    if (!AppConfig.isPublic) return;
    // Nothing to be pushed about until a class concerns this phone.
    if (!EnrolmentStore.hasAnyClass) return;

    try {
      if (!_firebase) {
        await Firebase.initializeApp();
        _firebase = true;
      }
      final messaging = FirebaseMessaging.instance;

      // Once. Listening again at every start is how one announcement came to
      // be drawn three times.
      if (!_listening) {
        _listening = true;
        // A token can be reissued at any time — after a restore, or when
        // Google decides to. A stale one silently stops receiving.
        messaging.onTokenRefresh.listen((fresh) {
          if (EnrolmentStore.hasAnyClass) unawaited(_register(fresh));
        });

        // With the app open Android shows nothing by itself, so this is the
        // one case the app has to draw the notification. And the announcement
        // itself is still on the server: fetch it, or the notification is
        // about something the app does not have.
        FirebaseMessaging.onMessage.listen((message) {
          _showWhileOpen(message);
          if (onPosted != null) unawaited(onPosted());
        });
        FirebaseMessaging.onMessageOpenedApp.listen((message) {
          onTapped?.call(payloadOf(message.data));
          if (onPosted != null) unawaited(onPosted());
        });
        // The tap that started the app. The sync that got here has already
        // fetched what it was about.
        final opened = await messaging.getInitialMessage();
        if (opened != null) onTapped?.call(payloadOf(opened.data));
      }

      // Android 13+ needs this; older versions grant it at install.
      final settings = await messaging.requestPermission(
        alert: true,
        badge: false,
        sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        return;
      }

      final token = await messaging.getToken();
      if (token != null) await _register(token);
    } catch (e) {
      debugPrint('PushService: could not start ($e)');
    }
  }

  /// What the server was last told, and by whom, so it is told once.
  static (String token, String user)? _told;

  /// Tell the server where to reach this phone.
  ///
  /// Keyed by the phone rather than by a class: a student may take subjects in
  /// two sections, and registering once per class would mean two pushes for
  /// one announcement.
  Future<void> _register(String token) async {
    try {
      final me = await ClassServer.whoAmI();
      if (me == null || _told == (token, me)) return;
      // Through a function, not a direct upsert. The table has no select
      // policy — who is in the class and how to reach them is not something
      // a member needs to read — and an upsert has to look for the row it
      // might replace, so every registration was refused and no push could
      // ever arrive.
      await ClassServer.ask(
        (c, _) => c.rpc('register_push_token', params: {'p_token': token}),
      );
      _told = (token, me);
    } catch (e) {
      debugPrint('PushService: could not register the token ($e)');
    }
  }

  void _showWhileOpen(RemoteMessage message) {
    final title = message.notification?.title ?? message.data['title'];
    final body = message.notification?.body ?? message.data['body'];
    if (title == null) return;

    unawaited(
      notifications.plugin
          .show(
            // Its own number each time: two classes cancelled on one morning
            // are two things to know.
            id: 0x7B100000 | ('$title$body'.hashCode & 0xFFFFF),
            title: title,
            body: body ?? '',
            notificationDetails: const NotificationDetails(
              android: NotificationService.classUrgent,
              iOS: DarwinNotificationDetails(),
            ),
            payload: payloadOf(message.data),
          )
          .catchError((Object e) => debugPrint('PushService: $e')),
    );
  }

  /// Something to do: opens the tasks, where it has just landed.
  static const classPayload = 'class-posted';

  /// Something to know. Opens Home, which shows the class's news.
  static const newsPayload = 'class-news';

  /// New subjects to pick. Opens Your class, where they are.
  static const offersPayload = 'class-offers';

  /// Where a tap on this push goes. An older server does not say what kind of
  /// announcement it was, and Home shows either.
  @visibleForTesting
  static String payloadOf(Map<String, dynamic> data) =>
      data['post_kind'] == 'assignment' || data['post_kind'] == 'quiz'
      ? classPayload
      : newsPayload;

  /// Stop receiving — used when somebody leaves every class they were in.
  static Future<void> forget() async {
    _told = null;
    if (!_firebase) return;
    try {
      final messaging = FirebaseMessaging.instance;
      final token = await messaging.getToken();
      if (token != null && await ClassServer.whoAmI() != null) {
        await ClassServer.ask(
          (c, _) => c.rpc('forget_push_token', params: {'p_token': token}),
        );
      }
    } catch (e) {
      debugPrint('PushService: could not unregister ($e)');
    }
    try {
      // Whatever the server heard, this phone stops listening.
      await FirebaseMessaging.instance.deleteToken();
    } catch (e) {
      debugPrint('PushService: could not drop the token ($e)');
    }
  }
}
