import 'package:flutter_test/flutter_test.dart';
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
}
