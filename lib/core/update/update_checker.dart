import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';

/// A newer Lecto, waiting on the website.
class AppUpdate {
  const AppUpdate({
    required this.versionName,
    required this.versionCode,
    required this.url,
    required this.sizeBytes,
    this.notes,
  });

  final String versionName;
  final int versionCode;
  final String url;
  final int sizeBytes;
  final String? notes;

  /// "45 MB", for a line that has to mean something on mobile data.
  String get size =>
      sizeBytes <= 0 ? '' : '${(sizeBytes / 1048576).round()} MB';
}

/// Checks whether a newer build exists.
///
/// An app handed out as an APK has no store behind it: without this, a bug
/// shipped to the class is permanent, because nobody goes back to a website
/// to see whether a file changed. That makes this less of a nicety than it
/// looks — it is the only way a fix reaches anyone.
///
/// The check is a plain GET of a static JSON file. It sends no identifier and
/// no payload, and carries nothing about the person or the phone beyond what
/// any web request carries. It is deliberately not behind the usage consent:
/// being unable to tell somebody their copy has a known bug in it is a worse
/// outcome than the fetch.
class UpdateChecker {
  UpdateChecker({http.Client? client, @visibleForTesting String? manifestUrl})
    : _client = client ?? http.Client(),
      _url = manifestUrl ?? AppConfig.updateManifestUrl;

  final http.Client _client;
  final String _url;

  static const _lastCheckKey = 'updateLastCheckedDay';
  static const _lastAnswerKey = 'updateLastManifest';
  static const _dismissedKey = 'updateDismissedVersion';

  static const _timeout = Duration(seconds: 10);

  /// The newest build, or null when this one is current.
  ///
  /// Asks the site once a day and remembers the answer for the rest of it.
  /// Throwing the answer away used to mean that whoever opened Settings first
  /// used up the day: the update was not offered at launch, and the row in
  /// Settings vanished on the second visit. [force] asks again regardless,
  /// for the button in Settings.
  Future<AppUpdate?> check({bool force = false}) async {
    if (_url.isEmpty) return null;

    try {
      final prefs = await SharedPreferences.getInstance();
      final today = _today();
      String body;
      final kept = prefs.getString(_lastAnswerKey);
      if (!force && prefs.getString(_lastCheckKey) == today && kept != null) {
        body = kept;
      } else {
        final response = await _client.get(Uri.parse(_url)).timeout(_timeout);
        if (response.statusCode != 200) return null;
        body = response.body;
        await prefs.setString(_lastCheckKey, today);
        await prefs.setString(_lastAnswerKey, body);
      }

      final json = jsonDecode(body) as Map<String, dynamic>;
      final update = AppUpdate(
        versionName: json['versionName'] as String? ?? '',
        versionCode: (json['versionCode'] as num?)?.toInt() ?? 0,
        url: json['url'] as String? ?? '',
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        notes: json['notes'] as String?,
      );
      if (update.url.isEmpty || update.versionCode <= 0) return null;

      final info = await PackageInfo.fromPlatform();
      final mine = int.tryParse(info.buildNumber) ?? 0;

      // Compare build numbers, not names. "1.10.0" sorts before "1.9.0" as a
      // string, and a release that refuses to offer itself is the kind of bug
      // nobody notices until it matters.
      return update.versionCode > mine ? update : null;
    } catch (e) {
      // Offline, a typo in the URL, a half-deployed site: none of them are
      // worth a word to the person using the app.
      debugPrint('UpdateChecker: could not check ($e)');
      return null;
    }
  }

  /// Whether this version has already been waved away once.
  static Future<bool> wasDismissed(AppUpdate update) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_dismissedKey) == update.versionName;
  }

  /// Don't offer this one again on launch. Settings still shows it.
  static Future<void> dismiss(AppUpdate update) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_dismissedKey, update.versionName);
  }

  static String _today() {
    final now = DateTime.now();
    return '${now.year}-${now.month}-${now.day}';
  }
}
