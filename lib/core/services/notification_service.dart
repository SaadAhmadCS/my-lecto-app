import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Local notifications: "recording saved" updates and class reminders.
///
/// Every notification carries a payload, and tapping one calls [onTapped]
/// with it. A recording ID opens that recording; class reminders use the
/// payloads defined in `ClassReminderService`.
class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  /// The shared plugin, for services that schedule their own notifications.
  FlutterLocalNotificationsPlugin get plugin => _plugin;

  /// Handles a tapped notification's payload; set once the router exists.
  void Function(String payload)? onTapped;

  bool _permissionRequested = false;

  static const _channel = AndroidNotificationDetails(
    'lecto_processing',
    'Lecture notes',
    channelDescription: 'When transcripts and study notes are ready',
    importance: Importance.high,
    priority: Priority.high,
  );

  /// What the class shared overnight. Worth seeing, not worth a buzz.
  static const classNews = AndroidNotificationDetails(
    'lecto_class',
    'Your class',
    channelDescription: 'Lectures and deadlines your class shared with you',
  );

  /// What a CR marked urgent.
  ///
  /// Its own channel, because Android fixes how loud one is when it is first
  /// made and never lets the app change it. Sharing the quiet one meant "class
  /// cancelled, starting now" slid into the drawer without a sound.
  static const classUrgent = AndroidNotificationDetails(
    'lecto_class_urgent',
    'Urgent from your CR',
    channelDescription: 'A cancelled class, a moved deadline, a surprise quiz',
    importance: Importance.high,
    priority: Priority.high,
    category: AndroidNotificationCategory.social,
  );

  Future<void> initialize() async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_lecto'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null) onTapped?.call(payload);
      },
    );
    await _makeChannel(classUrgent);
  }

  /// Made before anything is sent on it: with the app closed it is Android
  /// that draws a push, and it falls back to a silent one when it does not
  /// know the channel.
  Future<void> _makeChannel(AndroidNotificationDetails details) async {
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(
            AndroidNotificationChannel(
              details.channelId,
              details.channelName,
              description: details.channelDescription,
              importance: details.importance,
            ),
          );
    } catch (e) {
      debugPrint('NotificationService: could not make a channel: $e');
    }
  }

  /// Payload of the notification that launched the app, if any.
  Future<String?> launchPayload() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return null;
    return details!.notificationResponse?.payload;
  }

  /// Ask once per app run (Android 13+ / iOS), when a notification is about
  /// to become useful rather than at startup.
  Future<void> requestPermissionIfNeeded() async {
    if (_permissionRequested) return;
    _permissionRequested = true;
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, sound: true);
    } catch (e) {
      debugPrint('NotificationService: permission request failed: $e');
    }
  }

  Future<void> cancelAll() => _plugin.cancelAll();

  Future<void> showRecordingUpdate({
    required String recordingId,
    required String title,
    required String body,
  }) {
    return _plugin.show(
      // Stable per recording so a later update replaces the earlier one
      id: recordingId.hashCode & 0x7fffffff,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: _channel,
        iOS: DarwinNotificationDetails(),
      ),
      payload: recordingId,
    );
  }
}
