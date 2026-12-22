import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Holds on to this phone's place in the class.
///
/// Nobody in Lecto has an account. The session file *is* the student: lose it
/// and the server meets a stranger, who is in no class at all and has to be
/// let into every subject again. For a CR it is worse, because the class was
/// theirs and now it is nobody's.
///
/// The sign-in library throws the file away whenever a refresh is refused, and
/// it counts "too many people on this Wi-Fi, try later" as a refusal. Fifty
/// phones behind one campus address can earn that answer between them. So what
/// it throws away is kept here, and tried again before this phone is allowed
/// to become somebody new.
class KeptSession extends SharedPreferencesLocalStorage {
  KeptSession({required super.persistSessionKey});

  /// The name the library itself would have used, so a phone that joined with
  /// an earlier version is still signed in after updating.
  factory KeptSession.forUrl(String url) => KeptSession(
    persistSessionKey: 'sb-${Uri.parse(url).host.split('.').first}-auth-token',
  );

  static const _spareKey = 'classSpareSession';

  @override
  Future<void> persistSession(String persistSessionString) async {
    await super.persistSession(persistSessionString);
    await forgetSpare();
  }

  @override
  Future<void> removePersistedSession() async {
    final was = await accessToken();
    if (was != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_spareKey, was);
    }
    await super.removePersistedSession();
  }

  /// The session that was thrown away, if one was and it can still be read.
  static Future<String?> spare() async {
    final prefs = await SharedPreferences.getInstance();
    final text = prefs.getString(_spareKey);
    if (text == null) return null;
    try {
      final session = Session.fromJson(
        (jsonDecode(text) as Map).cast<String, dynamic>(),
      );
      if (session?.refreshToken != null) return text;
    } catch (_) {
      // Falls through. A session nobody can read is no use to anybody.
    }
    await forgetSpare();
    return null;
  }

  static Future<void> forgetSpare() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_spareKey);
  }

  /// Whether [error] really means this identity is finished.
  ///
  /// Only the server saying so counts. "Too many requests" is not that, and
  /// neither is a page of HTML from whatever sits between here and there.
  static bool isOver(AuthException error) =>
      error is AuthApiException &&
      const {'400', '401', '403', '404'}.contains(error.statusCode);
}
