import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:my_lecto/core/update/update_checker.dart';

void main() {
  group('what the update says', () {
    AppUpdate at(int code, {int size = 46859347}) => AppUpdate(
      versionName: '1.$code.0',
      versionCode: code,
      url: 'https://my-lecto.netlify.app/lecto.apk',
      sizeBytes: size,
    );

    test('a size reads the way a download is described', () {
      expect(at(2).size, '45 MB');
      expect(at(2, size: 0).size, isEmpty);
    });

    test('build numbers order correctly where version names do not', () {
      // The trap this exists to avoid: as strings, "1.10.0" sorts before
      // "1.9.0", so a release would refuse to offer itself.
      expect('1.10.0'.compareTo('1.9.0') < 0, isTrue);
      expect(at(10).versionCode > at(9).versionCode, isTrue);
    });
  });

  group('asking the site', () {
    const manifest =
        '{"versionName":"1.3.4","versionCode":10,'
        '"url":"https://my-lecto.pages.dev/lecto.apk","sizeBytes":30000000}';

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PackageInfo.setMockInitialValues(
        appName: 'Lecto',
        packageName: 'com.lecto.lecto',
        version: '1.3.3',
        buildNumber: '9',
        buildSignature: '',
      );
    });

    test('opening Settings first does not use up the day', () async {
      var asked = 0;
      final site = MockClient((_) async {
        asked++;
        return http.Response(manifest, 200);
      });
      UpdateChecker checker() =>
          UpdateChecker(client: site, manifestUrl: 'https://x.test/v.json');

      // Settings, then the launch check, then Settings again.
      expect((await checker().check())?.versionCode, 10);
      expect((await checker().check())?.versionCode, 10);
      expect((await checker().check())?.versionCode, 10);
      expect(asked, 1, reason: 'once a day is still once a day');

      expect((await checker().check(force: true))?.versionCode, 10);
      expect(asked, 2);
    });

    test('a site that cannot be reached is asked again later', () async {
      var up = false;
      final site = MockClient(
        (_) async =>
            up ? http.Response(manifest, 200) : http.Response('down', 503),
      );
      UpdateChecker checker() =>
          UpdateChecker(client: site, manifestUrl: 'https://x.test/v.json');

      expect(await checker().check(), isNull);
      up = true;
      expect((await checker().check())?.versionCode, 10);
    });

    test('nothing to offer when this is the newest', () async {
      final site = MockClient(
        (_) async => http.Response(
          '{"versionName":"1.3.3","versionCode":9,"url":"https://x.test/a.apk"}',
          200,
        ),
      );
      final checker = UpdateChecker(
        client: site,
        manifestUrl: 'https://x.test/v.json',
      );
      expect(await checker.check(), isNull);
      expect(await checker.check(), isNull);
    });
  });
}
