import 'package:package_info_plus/package_info_plus.dart';

/// What version this build actually is.
///
/// This used to be a const string typed into the settings screen, which meant
/// it was whatever somebody last remembered to change. The app shipped as
/// 1.3.1 and told everybody it was 1.2.1 — on the settings screen, and in the
/// body of every feedback email, where a wrong version number is worse than
/// no version number: it sends you looking at the wrong build for a bug.
///
/// Now it comes from the package itself, so it cannot disagree with what was
/// installed. The update check always read the real build number, which is
/// why it was right about being up to date while the screen above it was not.
class AppVersion {
  AppVersion._();

  static String _name = '';
  static String _build = '';

  /// "1.3.1" — what a person means by the version.
  static String get name => _name;

  /// "1.3.1 (7)" — what a bug report needs, because two builds can share a
  /// version name while only one of them has the fix.
  static String get full => _build.isEmpty ? _name : '$_name ($_build)';

  /// "lecto@1.3.4+10" — how crash reports name the build they came from.
  static String get release =>
      'lecto@$_name${_build.isEmpty ? '' : '+$_build'}';

  /// Read it once. Safe to call from anywhere, any number of times.
  static Future<String> load() async {
    if (_name.isNotEmpty) return _name;
    final info = await PackageInfo.fromPlatform();
    _name = info.version;
    _build = info.buildNumber;
    return _name;
  }
}
