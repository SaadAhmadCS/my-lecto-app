import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_populator.dart';

/// Two runs at once must not become two timetables.
///
/// The populator is started once when the app reaches the screen and again
/// when somebody comes back from joining a class, and the two overlap. Each
/// deletes this subject's classes and then inserts them, so the second delete
/// can land before the first insert — and the class appears on the timetable
/// twice. That happened on a real phone.
void main() {
  test('a second run joins the first rather than starting its own', () async {
    const populator = ClassPopulator();

    // Unconfigured in a test, so each run returns at once — the point is that
    // both callers get the *same* future rather than two racing ones.
    final a = populator.run();
    final b = populator.run();
    expect(identical(a, b), isTrue);

    await Future.wait([a, b]);

    // And once it is done, the next caller starts a fresh one.
    final c = populator.run();
    expect(identical(a, c), isFalse);
    await c;
  });
}
