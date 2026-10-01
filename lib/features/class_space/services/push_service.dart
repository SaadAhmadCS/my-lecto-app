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
  const PushService({required NotificationService notifications})
    : _notifications = notifications;

  final NotificationService _notifications;

  static bool _started = false;

  static bool get isOn => _started;

  /// Start Firebase, ask for permission, and tell the server where to reach
  /// this phone.
  ///
  /// Does nothing at all until somebody has joined a class: an app nobody has
  /// pointed at a section has nothing to be pushed about, and registering a
  /// token before then would be collecting a device id for no reason.
  Future<void> start() async {
    if (!AppConfig.isPublic) return;
    // Nothing to be pushed about until a class concerns this phone.
    if (!EnrolmentStore.hasAnyClass) return;

    try {
      if (!_started) {
        await Firebase.initializeApp();
        _started = true;
      }

      final messaging = FirebaseMessaging.instance;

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

      // A token can be reissued at any time — after a restore, or when
      // Google decides to. A stale one silently stops receiving.
      messaging.onTokenRefresh.listen((fresh) {
        if (EnrolmentStore.hasAnyClass) _register(fresh);
      });

      // With the app open Android shows nothing by itself, so this is the
      // one case the app has to draw the notification.
      FirebaseMessaging.onMessage.listen(_showWhileOpen);
    } catch (e) {
      debugPrint('PushService: could not start ($e)');
    }
  }

  /// Tell the server where to reach this phone.
  ///
  /// Keyed by the phone rather than by a class: a student may take subjects in
  /// two sections, and registering once per class would mean two pushes for
  /// one announcement.
  Future<void> _register(String token) async {
    final userId = await ClassServer.signIn();
    final client = ClassServer.client;
    if (client == null || userId == null) return;
    try {
      // Through a function, not a direct upsert. The table has no select
      // policy — who is in the class and how to reach them is not something
      // a member needs to read — and an upsert has to look for the row it
      // might replace, so every registration was refused and no push could
      // ever arrive.
      await client.rpc('register_push_token', params: {'p_token': token});
    } catch (e) {
      debugPrint('PushService: could not register the token ($e)');
    }
  }

  static const _channel = AndroidNotificationDetails(
    'lecto_class',
    'Your class',
    channelDescription: 'Assignments and quizzes posted by your CRs',
    importance: Importance.high,
    priority: Priority.high,
    category: AndroidNotificationCategory.social,
  );

  void _showWhileOpen(RemoteMessage message) {
    final title = message.notification?.title ?? message.data['title'];
    final body = message.notification?.body ?? message.data['body'];
    if (title == null) return;

    _notifications.plugin.show(
      id: 0x7B000002,
      title: title,
      body: body ?? '',
      notificationDetails: const NotificationDetails(
        android: _channel,
        iOS: DarwinNotificationDetails(),
      ),
      payload: classPayload,
    );
  }

  /// What a tap on a class notification carries. The app has no class feed to
  /// open — announcements land in Tasks and Quizzes — so this takes them to
  /// the thing that was actually added.
  static const classPayload = 'class-posted';

  /// Stop receiving — used when somebody leaves every class they were in.
  static Future<void> forget() async {
    if (!_started) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      final client = ClassServer.client;
      if (token != null && client != null) {
        await client.rpc('forget_push_token', params: {'p_token': token});
      }
      await FirebaseMessaging.instance.deleteToken();
    } catch (e) {
      debugPrint('PushService: could not unregister ($e)');
    }
  }
}
