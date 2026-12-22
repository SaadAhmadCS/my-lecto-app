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

  /// Who the server said this phone was when the list was written.
  static const _ownerKey = 'classOwner';

  /// See [heldOver].
  static const _heldKey = 'classHeldOver';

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

  /// Remember [subjects]. [owner] is who the server says this phone is.
  static Future<void> write(
    List<EnrolledSubject> subjects, {
    String? owner,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (owner != null) await _settleOwner(prefs, owner, subjects);
    await prefs.setString(
      _key,
      jsonEncode([for (final s in subjects) s.toJson()]),
    );
    _cached = subjects;
  }

  /// Subjects this phone was let into as somebody the server has forgotten.
  ///
  /// When a phone loses its place and the student types the code again, the
  /// server meets a stranger who is in nothing yet. Taking that at its word
  /// would clear their timetable for as long as it takes the CR to notice, so
  /// what they had stays until they are let in again or leave it themselves.
  static Future<Set<String>> heldOver() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_heldKey) ?? const []).toSet();
  }

  static Future<void> _settleOwner(
    SharedPreferences prefs,
    String owner,
    List<EnrolledSubject> fresh,
  ) async {
    final was = prefs.getString(_ownerKey);
    final held = (prefs.getStringList(_heldKey) ?? const <String>[]).toSet();
    if (was != null && was != owner) {
      // What was approved, not what was asked for: read from the phone in
      // case nothing has loaded it yet.
      if (_cached.isEmpty) await read();
      held.addAll([for (final s in approved) s.subjectId]);
    }
    held.removeAll([
      for (final s in fresh)
        if (s.isApproved) s.subjectId,
    ]);
    // Their CR has let them back in. Whatever they did not ask for again is
    // something they no longer take.
    if (fresh.any((s) => s.isApproved)) {
      held.retainAll([for (final s in fresh) s.subjectId]);
    }

    if (held.isEmpty) {
      await prefs.remove(_heldKey);
    } else {
      await prefs.setStringList(_heldKey, held.toList());
    }
    if (was != owner) await prefs.setString(_ownerKey, owner);
  }

  /// Take one subject out, because they left it.
  static Future<void> forget(String subjectId) async {
    await write(_cached.where((s) => s.subjectId != subjectId).toList());
    final prefs = await SharedPreferences.getInstance();
    final held = prefs.getStringList(_heldKey);
    if (held != null && held.remove(subjectId)) {
      await prefs.setStringList(_heldKey, held);
    }
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in [_key, _ownerKey, _heldKey]) {
      await prefs.remove(key);
    }
    _cached = const [];
  }
}
