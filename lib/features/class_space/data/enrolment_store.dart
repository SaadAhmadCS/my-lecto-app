import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'class_models.dart';

/// What this phone is enrolled in, kept on the phone.
///
/// A list, not one membership. A student takes six courses and may take them
/// across two sections — the old single-class model could not say that, and
/// the whole point of enrolling per subject is that it can.
///
/// Stored locally as well as on the server so that opening the app in a
/// basement lecture theatre still knows which classes you are in and can show
/// what it already had. None of it is proof of anything: the server checks
/// again on every request. It is just so the app works with no signal.
class EnrolmentStore {
  const EnrolmentStore._();

  static const _key = 'classEnrolments';

  static List<EnrolledSubject> _cached = const [];

  /// Read at launch, before the first frame, so Home is drawn right the first
  /// time rather than rearranging itself a moment later.
  static List<EnrolledSubject> get cached => _cached;

  /// The subjects a CR has actually approved. These are the ones that fill in
  /// the timetable and take lectures; a waiting one shows as waiting and does
  /// nothing else.
  static List<EnrolledSubject> get approved =>
      _cached.where((s) => s.isApproved).toList();

  static List<EnrolledSubject> get waiting =>
      _cached.where((s) => s.isWaiting).toList();

  /// Whether the class system concerns this phone at all. Everything to do
  /// with the server is skipped when this is false, which is most installs.
  static bool get hasAnyClass => _cached.isNotEmpty;

  /// Whether this phone is a CR of anything, which is what unlocks the class
  /// manager in Settings.
  static bool get isCr => _cached.any((s) => s.isCr);

  /// The subjects this phone is counted on to record.
  static List<EnrolledSubject> get recording =>
      _cached.where((s) => s.isApproved && s.isRecorder).toList();

  static Future<List<EnrolledSubject>> read() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return _cached = const [];
    try {
      final list = jsonDecode(raw) as List;
      return _cached = [
        for (final item in list)
          ?EnrolledSubject.fromJson((item as Map).cast<String, dynamic>()),
      ];
    } catch (_) {
      // A cache that cannot be read is worth starting over, never a crash on
      // the first screen.
      return _cached = const [];
    }
  }

  static Future<void> write(List<EnrolledSubject> subjects) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode([for (final s in subjects) s.toJson()]),
    );
    _cached = subjects;
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
    _cached = const [];
  }
}
