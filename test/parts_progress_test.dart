import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/recording/data/local/parts_progress.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which parts of a long lecture have been sent and pasted, through the app
/// being closed in between. That is what Android does to it while the AI app
/// is working.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a lecture nobody has started on has no progress', () async {
    final progress = await PartsProgress.of('r1');
    expect(progress.sent, isEmpty);
    expect(progress.pasted, isEmpty);
  });

  test('comes back the way it was left', () async {
    await PartsProgress.save('r1', sent: {1, 2, 12}, pasted: {1});
    await PartsProgress.save('r2', sent: {3}, pasted: {});

    final one = await PartsProgress.of('r1');
    expect(one.sent, {1, 2, 12});
    expect(one.pasted, {1});
    final two = await PartsProgress.of('r2');
    expect(two.sent, {3});
    expect(two.pasted, isEmpty);
  });

  test('is forgotten with the lecture', () async {
    await PartsProgress.save('r1', sent: {1}, pasted: {1});
    await PartsProgress.forget('r1');
    expect((await PartsProgress.of('r1')).sent, isEmpty);
  });

  test('something unreadable is no progress, not a crash', () async {
    SharedPreferences.setMockInitialValues({'parts_r1': 'x,|,2,|9'});
    final progress = await PartsProgress.of('r1');
    expect(progress.sent, isEmpty);
    expect(progress.pasted, {2});
  });
}
