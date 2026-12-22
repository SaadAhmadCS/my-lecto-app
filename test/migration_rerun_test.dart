import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A migration has to survive being run twice.
///
/// It is not guaranteed to run once. If the process is killed between the last
/// statement and the version being written — which is what force-stopping an
/// app during testing does — every later launch replays the whole step. A bare
/// `ALTER TABLE ... ADD COLUMN` then throws "duplicate column name", the open
/// fails, and somebody whose lectures are all still on disk is shown an empty
/// app.
///
/// That happened on a real phone with a term of recordings in it.
void main() {
  sqfliteFfiInit();

  late Database db;

  Future<Set<String>> columns(String table) async => {
    for (final r in await db.rawQuery('pragma table_info($table)'))
      r['name'] as String,
  };

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE subjects (id TEXT PRIMARY KEY, name TEXT NOT NULL,
        color TEXT NOT NULL)
    ''');
    await db.execute('''
      CREATE TABLE recordings (id TEXT PRIMARY KEY, subject_id TEXT NOT NULL,
        title TEXT NOT NULL)
    ''');
    // No timetable_slots: a version-1 database predates it, and step 2 is
    // what creates it.
    await db.execute(
      'CREATE TABLE photos (id TEXT PRIMARY KEY, recording_id TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE audio_chunks (id TEXT PRIMARY KEY, '
      'recording_id TEXT NOT NULL)',
    );
    // A term's work, which must still be there at the end.
    await db.insert('subjects', {
      'id': 's1',
      'name': 'Advanced Database Systems',
      'color': '#2e78e6',
    });
    await db.insert('recordings', {
      'id': 'r1',
      'subject_id': 's1',
      'title': 'Wednesday',
    });
  });

  tearDown(() => db.close());

  test('running every step twice changes nothing and throws nothing', () async {
    await RecordingDatabase.upgrade(db, 1, RecordingDatabase.version);
    await RecordingDatabase.upgrade(db, 1, RecordingDatabase.version);

    expect(await columns('subjects'), contains('class_subject_id'));
    expect(await columns('timetable_slots'), contains('class_subject_id'));
    expect(
      await columns('recordings'),
      containsAll(['from_note_id', 'studied_at', 'notes_mine']),
    );
    expect(await columns('timetable_slots'), contains('hidden'));
    expect(await columns('subjects'), containsAll(['ended_as', 'ended_at']));
  });

  test('a step replayed after it already applied does not throw', () async {
    // Exactly the state found on a real phone: the version-13 columns were
    // there, but the version was never written, so the step ran again on
    // every launch and the database refused to open.
    await db.execute('''
      CREATE TABLE timetable_slots (id TEXT PRIMARY KEY,
        subject_id TEXT NOT NULL, weekday INTEGER NOT NULL,
        start_minute INTEGER NOT NULL DEFAULT 0,
        end_minute INTEGER NOT NULL DEFAULT 0)
    ''');
    await RecordingDatabase.upgrade(db, 12, RecordingDatabase.version);
    await RecordingDatabase.upgrade(db, 12, RecordingDatabase.version);

    expect(await columns('subjects'), contains('class_subject_id'));
    expect((await db.query('recordings')).single['title'], 'Wednesday');
  });

  test('the lectures survive it', () async {
    await RecordingDatabase.upgrade(db, 1, RecordingDatabase.version);
    await RecordingDatabase.upgrade(db, 1, RecordingDatabase.version);

    expect((await db.query('recordings')).single['title'], 'Wednesday');
    expect(
      (await db.query('subjects')).single['name'],
      'Advanced Database Systems',
    );
  });
}
