import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import 'data_consent.dart';
import 'telemetry_events.dart';
import 'telemetry_guard.dart';
import 'telemetry_outbox.dart';
import 'telemetry_uploader.dart';

/// The one way anything in the app is allowed to record what happened.
///
/// It is built to be boring at the call site — `Telemetry.i.record(Ev.x)` —
/// and strict underneath. Four things are true of every call:
///
///   * with no consent, nothing is written anywhere, not even locally;
///   * a build without config never sends, so tests and dev builds are inert;
///   * properties pass [TelemetryGuard], so content cannot leak by accident;
///   * an unknown event name throws in debug and is dropped in release.
///
/// Recording never throws at the call site and never blocks the UI. If
/// analytics fails, the app carries on: nobody's lecture is worth an error
/// dialog about an event queue.
class Telemetry {
  Telemetry({TelemetryOutbox? outbox, TelemetryUploader? uploader, this.clock})
    : _outbox = outbox ?? TelemetryOutbox(),
      _uploader = uploader;

  static Telemetry i = Telemetry();

  final TelemetryOutbox _outbox;

  /// Test seam for "what day is it".
  final DateTime Function()? clock;

  DateTime get _now => clock?.call() ?? DateTime.now();

  static const _installIdKey = 'installId';
  static const _lastActiveDayKey = 'telemetryLastActiveDay';

  String? _installId;
  TelemetryUploader? _uploader;

  TelemetryOutbox get outbox => _outbox;

  TelemetryUploader get uploader =>
      _uploader ??= TelemetryUploader(outbox: _outbox);

  /// Send whatever is queued, if there is anywhere to send it and permission
  /// to do so. Never throws, never blocks anything the person is doing.
  Future<void> flush() => uploader.flush();

  /// Whether a call to [record] would store anything at all right now.
  bool get isRecording => AppConfig.canSend && DataConsentStore.cached.usage;

  /// A random id for this install. Not an account, not tied to the phone, and
  /// — this is the part that matters — not created until there is consent, so
  /// declining leaves nothing behind to identify.
  Future<String?> installId() async {
    if (!isRecording) return null;
    if (_installId != null) return _installId;

    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_installIdKey);
    if (id == null) {
      id = const Uuid().v4();
      await prefs.setString(_installIdKey, id);
    }
    return _installId = id;
  }

  /// Record that something happened.
  ///
  /// [props] must be counts, durations and short codes. Anything that looks
  /// like content is dropped by the guard rather than sent — see
  /// [TelemetryGuard]. Course names travel under `course` and only with the
  /// second consent.
  Future<void> record(
    String name, [
    Map<String, Object?> props = const {},
  ]) async {
    assert(
      Ev.all.contains(name),
      'Unknown telemetry event "$name". Add it to Ev, or do not send it — '
      'the taxonomy is the point.',
    );
    if (!Ev.all.contains(name)) return;
    if (!isRecording) return;

    try {
      final consent = DataConsentStore.cached;
      final dropped = <String>[];
      final safe = TelemetryGuard.clean(
        props,
        allowCourseNames: consent.courseDetails,
        dropped: dropped,
      );
      if (dropped.isNotEmpty) {
        // Loud in development, silent in the field. A dropped property is a
        // mistake in the calling code, not something the user should see.
        debugPrint(
          'Telemetry: dropped ${dropped.join(', ')} from "$name" — '
          'content may not be recorded.',
        );
      }

      final id = await installId();
      if (id != null) safe['install_id'] = id;

      await _outbox.add(name, safe, at: _now);
    } catch (e) {
      debugPrint('Telemetry: could not record "$name": $e');
    }
  }

  /// Record one `day_active` per calendar day, which is all that retention
  /// needs. Called at launch; cheap enough to call as often as you like.
  Future<void> markDayActive() async {
    if (!isRecording) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final today = _dayKey(_now);
      if (prefs.getString(_lastActiveDayKey) == today) return;
      await prefs.setString(_lastActiveDayKey, today);
      await record(Ev.dayActive);
    } catch (e) {
      debugPrint('Telemetry: could not mark the day active: $e');
    }
  }

  static String _dayKey(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')}';

  /// Turn collection on or off.
  ///
  /// Turning it off records one last event saying so — sent if it can be —
  /// and then wipes the queue. Without that last event the server cannot tell
  /// somebody who opted out from somebody whose phone broke, and would keep
  /// counting them as a user forever.
  Future<void> setConsent(DataConsent consent) async {
    final was = DataConsentStore.cached;

    // Written while the old consent still stands, which is what makes it
    // allowed: after the write there would be no permission to say anything.
    if (was.usage && !consent.usage) {
      await record(Ev.consentChanged, {'usage': false, 'was_on': true});
    }

    await DataConsentStore.write(consent);

    if (consent.usage) {
      await record(Ev.consentChanged, {
        'usage': true,
        'course_details': consent.courseDetails,
        'was_on': was.usage,
      });
    }

    // Send it now rather than at the next cold start. Saying yes and then
    // seeing nothing but clock icons on the transparency screen for a day
    // reads like the switch did nothing.
    unawaited(flush());
  }

  /// Delete everything collected, on the phone and on the server.
  ///
  /// The local wipe always happens. The server delete needs a network and can
  /// fail, which is what the returned flag says — the caller can then tell the
  /// person the truth instead of a reassuring lie.
  Future<bool> forgetEverything() async {
    var serverCleared = true;
    try {
      // Read the id before the local wipe, or there is nothing to delete by.
      // Straight from where it is kept: installId() answers null once sharing
      // is off, so somebody who turned it off and then asked for their data
      // to go was told "Deleted" while every row stayed on the server.
      final kept = await SharedPreferences.getInstance();
      final id = _installId ?? kept.getString(_installIdKey);
      if (id != null) {
        serverCleared = await uploader.deleteEverythingFor(id);
      }

      await _outbox.clear();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_installIdKey);
      await prefs.remove(_lastActiveDayKey);
      _installId = null;
      await DataConsentStore.clear();
    } catch (e) {
      debugPrint('Telemetry: could not forget: $e');
      return false;
    }
    return serverCleared;
  }
}
