import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The invented lectures are deleted off every phone that has them.
///
/// Two kinds accumulated while the app was only ever on one desk: the seeded
/// demo courses, and lectures "taken" from test classmates who do not exist.
/// Neither is harmless on a phone with a real term in it, because tasks and
/// quizzes are not stored — both are read out of a lecture's notes every time
/// the screen draws. An invented deadline ends up beside a real one.
void main() {
  sqfliteFfiInit();

  late Database db;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE subjects (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, color TEXT NOT NULL)
    ''');
    await db.execute('''
      CREATE TABLE recordings (
        id TEXT PRIMARY KEY, subject_id TEXT NOT NULL, title TEXT NOT NULL,
        from_author TEXT)
    ''');
    await db.execute('''
      CREATE TABLE timetable_slots (
        id TEXT PRIMARY KEY, subject_id TEXT NOT NULL, weekday INTEGER NOT NULL)
    ''');
    await db.execute(
      'CREATE TABLE photos (id TEXT PRIMARY KEY, recording_id TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE audio_chunks (id TEXT PRIMARY KEY, '
      'recording_id TEXT NOT NULL)',
    );
  });

  tearDown(() => db.close());

  Future<List<String>> ids(String table) async => (await db.query(
    table,
    columns: ['id'],
  )).map((r) => r['id'] as String).toList();

  group('the seeded demo courses', () {
    test('the lectures and their timetable go', () async {
      await db.insert('subjects', {
        'id': 'sample-db',
        'name': 'Advanced Database Systems',
        'color': '#2e78e6',
      });
      await db.insert('recordings', {
        'id': 'sample-db-1',
        'subject_id': 'sample-db',
        'title': 'Normalisation',
      });
      await db.insert('timetable_slots', {
        'id': 'sample-slot-1',
        'subject_id': 'sample-db',
        'weekday': 2,
      });
      await db.insert('photos', {'id': 'p1', 'recording_id': 'sample-db-1'});
      await db.insert('audio_chunks', {
        'id': 'c1',
        'recording_id': 'sample-db-1',
      });

      await RecordingDatabase.upgrade(db, 9, 11);

      expect(await ids('recordings'), isEmpty);
      expect(await ids('timetable_slots'), isEmpty);
      expect(await ids('subjects'), isEmpty);
      expect(await ids('photos'), isEmpty);
      expect(await ids('audio_chunks'), isEmpty);
    });

    test('a real lecture is never touched', () async {
      await db.insert('subjects', {
        'id': 'mine',
        'name': 'Theory of Automata',
        'color': '#7c3aed',
      });
      await db.insert('recordings', {
        'id': 'real-1',
        'subject_id': 'mine',
        'title': 'Pushdown automata',
      });
      await db.insert('photos', {'id': 'p2', 'recording_id': 'real-1'});

      await RecordingDatabase.upgrade(db, 9, 11);

      expect(await ids('recordings'), ['real-1']);
      expect(await ids('subjects'), ['mine']);
      expect(await ids('photos'), ['p2']);
    });

    test(
      'one the student made theirs stays, and so does their lecture',
      () async {
        // They loaded the samples, then recorded into one of the courses.
        // Deleting it would take their own recording with it.
        await db.insert('subjects', {
          'id': 'sample-ml',
          'name': 'Machine Learning Fundamentals',
          'color': '#128b62',
        });
        await db.insert('recordings', {
          'id': 'real-2',
          'subject_id': 'sample-ml',
          'title': 'Gradient descent',
        });
        // An untouched demo course goes even so.
        await db.insert('subjects', {
          'id': 'sample-toa',
          'name': 'Theory of Automata',
          'color': '#7c3aed',
        });

        await RecordingDatabase.upgrade(db, 9, 11);

        expect(await ids('subjects'), ['sample-ml']);
        expect(await ids('recordings'), ['real-2']);
      },
    );
  });

  group('lectures taken from a classmate', () {
    test('the taken one goes, what this phone recorded stays', () async {
      await db.insert('recordings', {
        'id': 'taken-1',
        'subject_id': 'db',
        'title': 'Normalisation - 1NF to 3NF',
        'from_author': 'Ahmed',
      });
      await db.insert('photos', {'id': 'p1', 'recording_id': 'taken-1'});
      await db.insert('recordings', {
        'id': 'mine-1',
        'subject_id': 'db',
        'title': 'Advanced Database Systems - Wed 30 Sep',
      });
      await db.insert('photos', {'id': 'p2', 'recording_id': 'mine-1'});

      await RecordingDatabase.upgrade(db, 10, 11);

      expect(await ids('recordings'), ['mine-1']);
      expect(await ids('photos'), [
        'p2',
      ], reason: 'a taken lecture takes its photos with it');
    });
  });

  test('a phone with none of either upgrades fine', () async {
    await db.insert('recordings', {
      'id': 'mine-1',
      'subject_id': 'db',
      'title': 'Linear Algebra',
    });
    await RecordingDatabase.upgrade(db, 9, 11);
    expect(await ids('recordings'), ['mine-1']);
  });
}
