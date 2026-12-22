import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/config/app_config.dart';
import 'package:my_lecto/core/telemetry/data_consent.dart';
import 'package:my_lecto/core/telemetry/telemetry.dart';
import 'package:my_lecto/core/telemetry/telemetry_events.dart';
import 'package:my_lecto/core/telemetry/crash_reporting.dart';
import 'package:my_lecto/core/telemetry/telemetry_guard.dart';
import 'package:my_lecto/core/telemetry/telemetry_outbox.dart';
import 'package:my_lecto/core/telemetry/telemetry_uploader.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('the content firewall', () {
    test('a transcript cannot leave, whatever it is called', () {
      final dropped = <String>[];
      final safe = TelemetryGuard.clean({
        'transcript': 'today we covered normalisation and third normal form',
        'notes_markdown': '## Key points',
        'sender': 'Muhammad Ameen',
        'message': 'assignment due friday',
        'minutes': 90,
      }, dropped: dropped);

      expect(safe, {'minutes': 90});
      expect(
        dropped,
        containsAll(['transcript', 'notes_markdown', 'sender', 'message']),
      );
    });

    test('prose is dropped even under an innocent key', () {
      // The name is fine. The value is a sentence, so it is content.
      final safe = TelemetryGuard.clean({
        'reason':
            'the student said the recording cut out during the lab demo '
            'and they had to start again',
      });
      expect(safe, isEmpty);
    });

    test('a newline is prose however short', () {
      expect(TelemetryGuard.clean({'reason': 'a\nb'}), isEmpty);
    });

    test('short codes, counts and flags go through', () {
      final props = {
        'reason': 'parse_failed',
        'parts': 4,
        'seconds': 812.5,
        'was_on': true,
        'sections': [1, 2, 3],
      };
      expect(TelemetryGuard.clean(props), props);
      expect(TelemetryGuard.isClean(props), isTrue);
    });

    test('nesting is refused, because content hides in it', () {
      final safe = TelemetryGuard.clean({
        'lecture': {'title': 'Advanced Database Systems'},
        'tags': ['ml', 'lab'],
        'n': 1,
      });
      expect(safe, {'n': 1});
    });

    test('a course name needs the second yes', () {
      const props = {'course': 'Advanced Database Systems', 'weekday': 3};

      expect(
        TelemetryGuard.clean(props),
        {'weekday': 3},
        reason: 'usage consent alone does not buy the course name',
      );
      expect(TelemetryGuard.clean(props, allowCourseNames: true), props);
    });

    test('consent to a course name is not consent to a paragraph', () {
      final safe = TelemetryGuard.clean({
        'course': 'a' * 200,
      }, allowCourseNames: true);
      expect(safe, isEmpty);
    });
  });

  group('the taxonomy', () {
    test('every name is unique and listed', () {
      // `all` is a Set, so a duplicated constant would silently shrink it.
      expect(Ev.all.length, 35);
      expect(Ev.all, contains(Ev.timeToNotes));
      expect(Ev.all, contains(Ev.consentChanged));
    });

    test('names are snake_case so they survive a SQL group by', () {
      for (final name in Ev.all) {
        expect(
          name,
          matches(RegExp(r'^[a-z][a-z0-9_]*$')),
          reason: '"$name" would need quoting in SQL',
        );
      }
    });
  });

  group('the consent gate', () {
    tearDown(() => DataConsentStore.overrideCacheForTesting(null));

    test('a build with no config cannot send, consented or not', () {
      DataConsentStore.overrideCacheForTesting(
        const DataConsent(usage: true, courseDetails: true, asked: true),
      );
      expect(AppConfig.canSend, isFalse, reason: 'tests compile with no keys');
      expect(Telemetry.i.isRecording, isFalse);
    });

    test('nothing is recorded before anyone is asked', () {
      DataConsentStore.overrideCacheForTesting(const DataConsent());
      expect(Telemetry.i.isRecording, isFalse);
    });

    test('an install id is never minted without consent', () async {
      DataConsentStore.overrideCacheForTesting(const DataConsent());
      expect(await Telemetry.i.installId(), isNull);
    });
  });

  group('turning it off', () {
    test('withdrawing usage takes course details with it', () {
      const on = DataConsent(usage: true, courseDetails: true, asked: true);
      final off = on.copyWith(usage: false);

      expect(off.courseDetails, isFalse);
      expect(off.isOff, isTrue);
      expect(off.asked, isTrue, reason: 'they were asked; that stays true');
    });
  });

  group('crash reporting', () {
    tearDown(() => DataConsentStore.overrideCacheForTesting(null));

    test('a build with no DSN never starts Sentry', () async {
      DataConsentStore.overrideCacheForTesting(
        const DataConsent(usage: true, asked: true),
      );
      var ran = false;
      await CrashReporting.start(runApp: () async => ran = true);

      expect(AppConfig.hasCrashReporting, isFalse, reason: 'tests have no DSN');
      expect(CrashReporting.isOn, isFalse);
      expect(ran, isTrue, reason: 'the app must still start');
    });

    test('without consent nothing starts and the app still runs', () async {
      DataConsentStore.overrideCacheForTesting(const DataConsent());
      var ran = false;
      await CrashReporting.start(runApp: () async => ran = true);
      expect(CrashReporting.isOn, isFalse);
      expect(ran, isTrue);
    });

    test('capturing before it starts is a no-op, not a crash', () {
      // AppErrorHandler reports every error it sees, including ones thrown
      // before Sentry exists. Reporting must never itself throw.
      expect(
        () => CrashReporting.capture(Exception('boom'), StackTrace.current),
        returnsNormally,
      );
    });
  });

  group('delete everything', () {
    test('reaches the server even after sharing was turned off', () async {
      // Turned off first, then asked to delete: the id was "not there" and
      // nothing on the server was touched, while the screen said Deleted.
      SharedPreferences.setMockInitialValues({'installId': 'install-1'});
      final outbox = _EmptyOutbox();
      final server = _ServerThatRemembers(outbox);
      final telemetry = Telemetry(outbox: outbox, uploader: server);

      final cleared = await telemetry.forgetEverything();

      expect(server.asked, ['install-1']);
      expect(cleared, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('installId'), isNull);
    });

    test('says so when the server could not be reached', () async {
      SharedPreferences.setMockInitialValues({'installId': 'install-1'});
      final outbox = _EmptyOutbox();
      final telemetry = Telemetry(
        outbox: outbox,
        uploader: _ServerThatRemembers(outbox, answers: false),
      );

      expect(await telemetry.forgetEverything(), isFalse);
    });

    test('nothing to delete when nothing was ever sent', () async {
      SharedPreferences.setMockInitialValues({});
      final outbox = _EmptyOutbox();
      final server = _ServerThatRemembers(outbox);

      final cleared = await Telemetry(
        outbox: outbox,
        uploader: server,
      ).forgetEverything();

      expect(server.asked, isEmpty);
      expect(cleared, isTrue);
    });
  });
}

class _EmptyOutbox extends TelemetryOutbox {
  @override
  Future<void> clear() async {}
}

class _ServerThatRemembers extends TelemetryUploader {
  _ServerThatRemembers(TelemetryOutbox outbox, {this.answers = true})
    : super(outbox: outbox);

  final bool answers;
  final asked = <String>[];

  @override
  Future<bool> deleteEverythingFor(String installId) async {
    asked.add(installId);
    return answers;
  }
}
