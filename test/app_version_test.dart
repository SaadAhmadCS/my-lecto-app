import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app must not be able to lie about which version it is.
///
/// It did. `const String appVersion = '1.2.1'` sat in the settings screen and
/// had to be changed by hand every release. 1.3.0 shipped, then 1.3.1, and
/// both told the person holding the phone they were on 1.2.1 — on the settings
/// row and in the body of every feedback email, which is where it does real
/// damage: a bug report with the wrong version sends you reading the wrong
/// build.
///
/// Nothing here checks what the version is. They check that no human is being
/// asked to remember it, which is the part that failed.
void main() {
  final lib = Directory('lib');

  List<File> dartFiles() => lib
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  test('no source file hardcodes a version number', () {
    final version = RegExp(r"""=\s*['"]\d+\.\d+\.\d+['"]""");
    final offenders = <String>[];

    for (final file in dartFiles()) {
      final text = file.readAsStringSync();
      for (final line in text.split('\n')) {
        // A default for something read from the build is fine: it is declared
        // next to the thing it belongs to and cannot drift silently.
        if (line.contains('fromEnvironment') || line.contains('defaultValue')) {
          continue;
        }
        if (version.hasMatch(line) &&
            RegExp(
              r'version|appVersion|buildNumber',
              caseSensitive: false,
            ).hasMatch(line)) {
          offenders.add('${file.path}: ${line.trim()}');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'These would have to be edited by hand every release, and one '
          'day will not be:\n  ${offenders.join('\n  ')}',
    );
  });

  test('the version comes from the package, not from a constant', () {
    final holder = File('lib/core/config/app_version.dart');
    expect(
      holder.existsSync(),
      isTrue,
      reason: 'AppVersion is where the version is allowed to come from',
    );

    final text = holder.readAsStringSync();
    expect(
      text,
      contains('PackageInfo.fromPlatform'),
      reason: 'it must read what was actually installed',
    );
  });

  test('the settings screen asks AppVersion rather than carrying its own', () {
    final screen = File(
      'lib/features/settings/presentation/screens/settings_screen.dart',
    ).readAsStringSync();

    expect(screen, contains('AppVersion'));
    expect(
      screen.contains("const String appVersion"),
      isFalse,
      reason: 'that constant is exactly what shipped the wrong number twice',
    );
  });

  test('what a bug report carries includes the build, not just the name', () {
    // 1.3.1 (7) and 1.3.1 (8) can differ by the fix you are looking for.
    final holder = File('lib/core/config/app_version.dart').readAsStringSync();
    expect(holder, contains('buildNumber'));
    expect(holder, contains(r'$_name ($_build)'));
  });
}
