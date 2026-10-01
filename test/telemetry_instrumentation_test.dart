import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/telemetry/screen_observer.dart';
import 'package:my_lecto/core/telemetry/telemetry_events.dart';
import 'package:my_lecto/core/telemetry/telemetry_guard.dart';

void main() {
  group('screen names carry no identity', () {
    test('a recording id is replaced by its shape', () {
      expect(
        ScreenObserver.screenNameOf('/recording/8f2a10c4-6b51-4d9e-9f3a-77'),
        '/recording/:id',
      );
    });

    test('query parameters are dropped whole', () {
      // The title of a lecture is content, and it rides in the query string.
      expect(
        ScreenObserver.screenNameOf(
          '/recording/abcdef0123456789?title=Advanced%20Database%20Systems',
        ),
        '/recording/:id',
      );
      expect(
        ScreenObserver.screenNameOf('/exam-prep?subjectId=mth-241&exam=Mid'),
        '/exam-prep',
      );
    });

    test('ordinary screens come through as themselves', () {
      expect(ScreenObserver.screenNameOf('/home'), '/home');
      expect(ScreenObserver.screenNameOf('/study-time'), '/study-time');
      expect(ScreenObserver.screenNameOf('/class-groups'), '/class-groups');
      expect(ScreenObserver.screenNameOf('/'), '/');
    });

    test('numeric segments are ids too', () {
      expect(ScreenObserver.screenNameOf('/subjects/42'), '/subjects/:id');
    });

    test('an unnamed route is not recorded at all', () {
      expect(ScreenObserver.screenNameOf(null), isNull);
      expect(ScreenObserver.screenNameOf(''), isNull);
    });

    test('whatever comes out still passes the guard', () {
      // Belt and braces: even if the stripping above were wrong one day, the
      // guard is what actually stops it, so assert they agree.
      for (final route in [
        '/recording/8f2a10c4-6b51-4d9e-9f3a-77?title=Machine%20Learning',
        '/subjects/12',
        '/home',
      ]) {
        final name = ScreenObserver.screenNameOf(route)!;
        expect(TelemetryGuard.isClean({'screen': name}), isTrue);
        expect(name, isNot(contains('title')));
        expect(name.length, lessThan(TelemetryGuard.maxStringLength));
      }
    });
  });

  group('the instrumented events exist in the taxonomy', () {
    test('everything the app now records is declared', () {
      // A typo'd name asserts at runtime in debug, which a phone-less CI run
      // would never reach. This is the cheap version of that check.
      const used = [
        Ev.recordingStarted,
        Ev.recordingStopped,
        Ev.recordingFailed,
        Ev.shareStarted,
        Ev.sharePartCompleted,
        Ev.shareAbandoned,
        Ev.notesPasted,
        Ev.notesParseFailed,
        Ev.timeToNotes,
        Ev.lectureMarkedStudied,
        Ev.backlogSnapshot,
        Ev.classOutcome,
        Ev.classReminderTapped,
        Ev.studyReminderTapped,
        Ev.screenView,
        Ev.backOutWithoutAction,
      ];
      for (final name in used) {
        expect(Ev.all, contains(name), reason: '"$name" is not in Ev.all');
      }
    });
  });

  group('the properties actually sent survive the guard', () {
    test(
      'a class outcome keeps its numbers and drops its course by default',
      () {
        final props = <String, Object?>{
          'weekday': 3,
          'start_min': 508,
          'minutes': 90,
          'is_lab': true,
          'reminder_on': true,
          'recorded': false,
          'course': 'Advanced Database Systems Lab',
        };

        expect(TelemetryGuard.clean(props), {
          'weekday': 3,
          'start_min': 508,
          'minutes': 90,
          'is_lab': true,
          'reminder_on': true,
          'recorded': false,
        });

        expect(
          TelemetryGuard.clean(props, allowCourseNames: true)['course'],
          'Advanced Database Systems Lab',
        );
      },
    );

    test('time to notes is only numbers', () {
      const props = {'seconds': 60420, 'lecture_minutes': 167, 'parts': 4};
      expect(TelemetryGuard.clean(props), props);
    });

    test('a parse failure reports a code, never the clipboard', () {
      expect(TelemetryGuard.clean({'reason': 'too_short', 'chars': 12}), {
        'reason': 'too_short',
        'chars': 12,
      });
    });
  });
}
