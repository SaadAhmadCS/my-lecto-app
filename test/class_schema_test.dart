import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A fresh install and an upgraded phone must end up with the same schema.
///
/// They are built by different code — onCreate writes the current tables,
/// while an upgrade replays thirteen steps — and the two drifting apart is
/// how a column ends up missing on exactly one kind of device.
void main() {
  sqfliteFfiInit();

  Future<Set<String>> columns(Database db, String table) async => {
    for (final r in await db.rawQuery('pragma table_info($table)'))
      r['name'] as String,
  };

  test('the class columns exist after an upgrade from v12', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE subjects (id TEXT PRIMARY KEY, name TEXT NOT NULL,
        color TEXT NOT NULL)
    ''');
    await db.execute('''
      CREATE TABLE timetable_slots (id TEXT PRIMARY KEY,
        subject_id TEXT NOT NULL, weekday INTEGER NOT NULL)
    ''');
    await db.execute('''
      CREATE TABLE recordings (id TEXT PRIMARY KEY, subject_id TEXT NOT NULL,
        title TEXT NOT NULL, from_author TEXT)
    ''');
    await db.execute(
      'CREATE TABLE photos (id TEXT PRIMARY KEY, '
      'recording_id TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE audio_chunks (id TEXT PRIMARY KEY, '
      'recording_id TEXT NOT NULL)',
    );

    await RecordingDatabase.upgrade(db, 12, 13);

    expect(await columns(db, 'subjects'), contains('class_subject_id'));
    expect(await columns(db, 'timetable_slots'), contains('class_subject_id'));
    expect(
      await columns(db, 'class_posts'),
      containsAll([
        'id',
        'class_subject_id',
        'kind',
        'title',
        'due_at',
        'author',
        'done_at',
      ]),
    );
    await db.close();
  });
}
