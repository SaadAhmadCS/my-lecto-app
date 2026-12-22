import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/errors/error_messages.dart';
import 'package:my_lecto/features/class_space/data/class_server.dart';
import 'package:my_lecto/features/handoff/data/handoff_bundle.dart';
import 'package:my_lecto/features/handoff/data/handoff_service.dart';
import 'package:my_lecto/features/handoff/data/handoff_crypto.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';

void main() {
  group('the code', () {
    test('is eight characters a person can read off a screen', () {
      for (var i = 0; i < 200; i++) {
        final code = HandoffCrypto.newCode();
        expect(code.length, 8);
        for (final c in code.split('')) {
          expect(
            HandoffCrypto.codeAlphabet.contains(c),
            isTrue,
            reason: '$c is not in the alphabet',
          );
        }
        // The pairs that get misread are never both present: no O or 0,
        // no I or 1, no S or 5. L is in, because 1 is not.
        expect(code, isNot(matches(r'[O0I1S5]')));
      }
    });

    test('does not repeat itself', () {
      final seen = {for (var i = 0; i < 500; i++) HandoffCrypto.newCode()};
      expect(seen.length, 500);
    });

    test('the id says nothing about the code it came from', () {
      final code = HandoffCrypto.newCode();
      final id = HandoffCrypto.idFor(code);
      expect(id.length, 32);
      expect(id, matches(r'^[0-9a-f]{32}$'));
      expect(id, isNot(contains(code.toLowerCase())));
    });

    test('the id is the same however the code is typed', () {
      expect(HandoffCrypto.idFor('T7KQ2MXD'), HandoffCrypto.idFor('t7kq2mxd'));
      expect(
        HandoffCrypto.idFor('T7KQ2MXD'),
        HandoffCrypto.idFor(' T7KQ2MXD '),
      );
    });

    test('two codes never share an id', () {
      final ids = {
        for (var i = 0; i < 300; i++)
          HandoffCrypto.idFor(HandoffCrypto.newCode()),
      };
      expect(ids.length, 300);
    });
  });

  group('sealing', () {
    test('what comes back carries no key material', () {
      final sealed = HandoffCrypto.seal('T7KQ2MXD', '{"hello":"world"}');
      final text = jsonEncode(sealed);
      expect(text, isNot(contains('T7KQ2MXD')));
      expect(text, isNot(contains('hello')));
      expect(text, isNot(contains('world')));
      expect(
        sealed.keys,
        containsAll(['v', 'enc', 'kdf', 'salt', 'nonce', 'body']),
      );
    });

    test('opens with the right code', () {
      const plain = '{"lectures":[{"title":"Normal forms"}]}';
      final sealed = HandoffCrypto.seal('T7KQ2MXD', plain);
      expect(HandoffCrypto.open('T7KQ2MXD', sealed), plain);
    });

    test('opens however the code is typed, as a tired person would', () {
      const plain = '{"a":1}';
      final sealed = HandoffCrypto.seal('T7KQ2MXD', plain);
      expect(HandoffCrypto.open('t7kq2mxd', sealed), plain);
      expect(HandoffCrypto.open(' T7KQ2MXD ', sealed), plain);
    });

    test('refuses a wrong code', () {
      final sealed = HandoffCrypto.seal('T7KQ2MXD', '{"a":1}');
      expect(() => HandoffCrypto.open('T7KQ2MXE', sealed), throwsA(anything));
    });

    test('refuses a bundle somebody changed', () {
      final sealed = HandoffCrypto.seal('T7KQ2MXD', '{"a":1}');
      final body = base64.decode(sealed['body'] as String);
      body[3] ^= 0xFF;
      final tampered = {...sealed, 'body': base64.encode(body)};
      expect(() => HandoffCrypto.open('T7KQ2MXD', tampered), throwsA(anything));
    });

    test('refuses a bundle from a version it does not know', () {
      final sealed = HandoffCrypto.seal('T7KQ2MXD', '{"a":1}');
      expect(
        () => HandoffCrypto.open('T7KQ2MXD', {...sealed, 'v': 99}),
        throwsA(isA<FormatException>()),
      );
    });

    test('the same notes sealed twice look nothing alike', () {
      const plain = '{"a":1}';
      final one = HandoffCrypto.seal('T7KQ2MXD', plain);
      final two = HandoffCrypto.seal('T7KQ2MXD', plain);
      expect(one['salt'], isNot(two['salt']));
      expect(one['nonce'], isNot(two['nonce']));
      expect(one['body'], isNot(two['body']));
    });

    test('survives what people actually write in notes', () {
      const plain = '{"n":"café · naïve · 日本語 · 🎓 · \\"quoted\\" · \\n"}';
      final sealed = HandoffCrypto.seal('T7KQ2MXD', plain);
      expect(HandoffCrypto.open('T7KQ2MXD', sealed), plain);
    });

    test('says how it was locked, so the website can check', () {
      final sealed = HandoffCrypto.seal('T7KQ2MXD', '{}');
      expect(sealed['enc'], 'A256GCM');
      expect(sealed['kdf'], 'PBKDF2-SHA256-200000');
      expect(sealed['v'], HandoffCrypto.version);
    });
  });

  group('the bundle', () {
    late Database db;

    setUpAll(() => sqfliteFfiInit());

    setUp(() async {
      databaseFactory = databaseFactoryFfi;
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await db.execute('''
        CREATE TABLE subjects (id TEXT PRIMARY KEY, name TEXT NOT NULL,
          color TEXT NOT NULL DEFAULT '#6366F1', lab_of TEXT, teacher TEXT,
          created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
          class_subject_id TEXT)''');
      await db.execute('''
        CREATE TABLE timetable_slots (id TEXT PRIMARY KEY, subject_id TEXT NOT NULL,
          weekday INTEGER NOT NULL, start_minute INTEGER NOT NULL,
          end_minute INTEGER NOT NULL, room TEXT,
          is_lab INTEGER NOT NULL DEFAULT 0, remind INTEGER NOT NULL DEFAULT 1,
          created_at TEXT NOT NULL)''');
      await db.execute('''
        CREATE TABLE recordings (id TEXT PRIMARY KEY, subject_id TEXT NOT NULL,
          title TEXT NOT NULL, status TEXT, audio_format TEXT,
          chunk_duration_min INTEGER, total_duration_ms INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
          notes_markdown TEXT, transcript_markdown TEXT, notes_updated_at TEXT,
          studied_at TEXT, from_note_id TEXT, from_author TEXT)''');
      RecordingDatabase.overrideForTesting(db);
    });

    tearDown(() async {
      RecordingDatabase.overrideForTesting(null);
      await db.close();
    });

    Future<void> subject(String id, String name, {String? classId}) =>
        db.insert('subjects', {
          'id': id,
          'name': name,
          'color': '#6366F1',
          'created_at': '2026-10-01T00:00:00.000',
          'updated_at': '2026-10-01T00:00:00.000',
          'class_subject_id': classId,
        });

    Future<void> lecture(
      String id,
      String subjectId,
      String title, {
      String? notes,
      String? transcript,
    }) => db.insert('recordings', {
      'id': id,
      'subject_id': subjectId,
      'title': title,
      'total_duration_ms': 4980000,
      'created_at': '2026-10-01T09:00:00.000',
      'updated_at': '2026-10-01T09:00:00.000',
      'notes_markdown': notes,
      'transcript_markdown': transcript,
    });

    test('carries subjects, the timetable and lectures with notes', () async {
      await subject('s1', 'Databases', classId: 'cls-1');
      await subject('s2', 'My own revision');
      await db.insert('timetable_slots', {
        'id': 't1',
        'subject_id': 's1',
        'weekday': 3,
        'start_minute': 510,
        'end_minute': 600,
        'room': 'F-11',
        'created_at': '2026-10-01T00:00:00.000',
      });
      await lecture('r1', 's1', 'Normal forms', notes: '## Summary\nYes.');

      final bundle = await HandoffBundle.build(deviceName: 'Pixel 7');
      expect(bundle['v'], HandoffBundle.version);
      expect(bundle['device'], 'Pixel 7');
      expect((bundle['subjects'] as List).length, 2);
      expect((bundle['slots'] as List).length, 1);
      expect((bundle['lectures'] as List).length, 1);

      final mine = (bundle['subjects'] as List).firstWhere(
        (s) => s['name'] == 'My own revision',
      );
      expect(
        mine['fromClass'],
        isFalse,
        reason: 'a subject somebody added themselves is not a class one',
      );
      final theirs = (bundle['subjects'] as List).firstWhere(
        (s) => s['name'] == 'Databases',
      );
      expect(theirs['fromClass'], isTrue);
    });

    test(
      'leaves out a lecture with no notes, which has nothing to study',
      () async {
        await subject('s1', 'Databases');
        await lecture('r1', 's1', 'Has notes', notes: '## Summary\nYes.');
        await lecture('r2', 's1', 'Still waiting for notes');
        await lecture('r3', 's1', 'Empty notes', notes: '   ');

        final bundle = await HandoffBundle.build();
        final titles = [for (final l in bundle['lectures'] as List) l['title']];
        expect(titles, ['Has notes']);
      },
    );

    test('never carries a transcript', () async {
      await subject('s1', 'Databases');
      await lecture(
        'r1',
        's1',
        'With one',
        notes: '## Summary\nKept.',
        transcript: 'SECRET ROOM TALK',
      );

      final text = await HandoffBundle.json();
      expect(text, contains('Kept.'));
      expect(text, isNot(contains('SECRET ROOM TALK')));
      expect(text, isNot(contains('transcript')));
    });

    test('turns milliseconds into the minutes a person would say', () async {
      await subject('s1', 'Databases');
      await lecture('r1', 's1', 'A lecture', notes: '# x');
      final bundle = await HandoffBundle.build();
      expect((bundle['lectures'] as List).first['minutes'], 83);
    });

    test('describes itself honestly before anything is sent', () async {
      await subject('s1', 'Databases');
      await lecture('r1', 's1', 'A lecture', notes: '# x');
      final bundle = await HandoffBundle.build();
      final about = HandoffBundle.describe(bundle);
      expect(about.lectures, 1);
      expect(about.subjects, 1);
      expect(about.bytes, greaterThan(0));
    });

    test(
      'an empty phone makes an empty bundle rather than falling over',
      () async {
        final bundle = await HandoffBundle.build();
        expect(bundle['lectures'], isEmpty);
        expect(bundle['subjects'], isEmpty);
        expect(HandoffBundle.describe(bundle).lectures, 0);
      },
    );

    test('a whole bundle survives the round trip', () async {
      await subject('s1', 'Databases');
      await lecture(
        'r1',
        's1',
        'Normal forms',
        notes:
            '## Summary\nNormalisation — café 日本語 🎓\n\n## Tasks\n- [ ] Read',
      );

      final code = HandoffCrypto.newCode();
      final sealed = HandoffCrypto.seal(code, await HandoffBundle.json());
      final back = jsonDecode(HandoffCrypto.open(code, sealed));
      expect(back['lectures'][0]['title'], 'Normal forms');
      expect(back['lectures'][0]['notes'], contains('日本語'));
    });
  });

  group('sizes people will actually have', () {
    test('a term of notes still fits well under the eight megabyte limit', () {
      // 150 lectures of fifteen kilobytes, which is a heavy term.
      final notes = 'x' * 15000;
      final bundle = {
        'v': 1,
        'lectures': [
          for (var i = 0; i < 150; i++)
            {'id': 'r$i', 'title': 'Lecture $i', 'notes': notes},
        ],
      };
      final sealed = HandoffCrypto.seal('T7KQ2MXD', jsonEncode(bundle));
      final bytes = utf8.encode(jsonEncode(sealed)).length;
      expect(bytes, lessThan(8 * 1024 * 1024));
      expect(HandoffBundle.size(bytes), isNotEmpty);
    });

    test('with no way to the server, says so in a sentence', () async {
      // It used to reach for a connection nothing had opened, so everybody
      // who had never touched the class screens got "You must initialize the
      // supabase instance" printed on their phone. A build with no server
      // (the dev build, or a test) is the same path.
      Object? failure;
      try {
        await const HandoffService().send();
      } catch (e) {
        failure = e;
      }

      expect(failure, isA<ClassError>());
      final shown = ErrorMessages.from(failure!, action: 'send your notes');
      expect(shown, isNot(contains('initialize')));
      expect(shown, isNot(contains('Exception')));
      expect(shown, contains('server'));
    });
  });
}
