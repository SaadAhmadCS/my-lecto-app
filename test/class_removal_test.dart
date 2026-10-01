import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_populator.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Taking a subject back out of a phone.
///
/// Runs when a CR deletes a subject, or takes somebody out of one. The hard
/// part is that the student's own work lives in the same folder, and none of
/// it belongs to the class.
void main() {
  sqfliteFfiInit();

  late Database db;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE subjects (id TEXT PRIMARY KEY, name TEXT NOT NULL,
        color TEXT NOT NULL, class_subject_id TEXT)
    ''');
    await db.execute('''
      CREATE TABLE recordings (id TEXT PRIMARY KEY, subject_id TEXT NOT NULL,
        title TEXT NOT NULL, from_note_id TEXT, from_author TEXT)
    ''');
    await db.execute('''
      CREATE TABLE timetable_slots (id TEXT PRIMARY KEY,
        subject_id TEXT NOT NULL, weekday INTEGER NOT NULL,
        class_subject_id TEXT)
    ''');
    await db.execute('''
      CREATE TABLE class_posts (id TEXT PRIMARY KEY,
        class_subject_id TEXT NOT NULL, kind TEXT, title TEXT)
    ''');

    await db.insert('subjects', {
      'id': 'local-1',
      'name': 'Advanced Database Systems',
      'color': '#2e78e6',
      'class_subject_id': 'class-1',
    });
    // The class's weekly slot, and one the student added themselves.
    await db.insert('timetable_slots', {
      'id': 'slot-class',
      'subject_id': 'local-1',
      'weekday': 3,
      'class_subject_id': 'class-1',
    });
    await db.insert('timetable_slots', {
      'id': 'slot-mine',
      'subject_id': 'local-1',
      'weekday': 5,
    });
    await db.insert('class_posts', {
      'id': 'post-1',
      'class_subject_id': 'class-1',
      'kind': 'assignment',
      'title': 'Assignment 3',
    });
    // One lecture a classmate shared, one this phone recorded.
    await db.insert('recordings', {
      'id': 'shared-1',
      'subject_id': 'local-1',
      'title': 'Wednesday',
      'from_note_id': 'post-x',
      'from_author': 'Ahmed',
    });
    await db.insert('recordings', {
      'id': 'mine-1',
      'subject_id': 'local-1',
      'title': 'My own recording',
    });

    RecordingDatabase.overrideForTesting(db);
  });

  tearDown(() async {
    RecordingDatabase.overrideForTesting(null);
    await db.close();
  });

  Future<List<String>> ids(String table) async => (await db.query(
    table,
    columns: ['id'],
  )).map((r) => r['id'] as String).toList();

  test('the class takes back only what it gave', () async {
    await ClassPopulator.removeSubject('class-1');

    expect(
      await ids('timetable_slots'),
      ['slot-mine'],
      reason: 'the class slot goes, the one they added stays',
    );
    expect(await ids('class_posts'), isEmpty);
    expect(
      await ids('recordings'),
      ['mine-1'],
      reason: 'a shared lecture goes; what this phone recorded is theirs',
    );
  });

  test('a folder holding their work stays, unlinked', () async {
    // Deleting it would take their own recording with it, which is the app
    // destroying somebody's work over a membership change.
    await ClassPopulator.removeSubject('class-1');

    final subject = (await db.query('subjects')).single;
    expect(subject['name'], 'Advanced Database Systems');
    expect(
      subject['class_subject_id'],
      isNull,
      reason: 'it is theirs alone now, and will not be touched again',
    );
  });

  test('an empty folder goes with the subject', () async {
    // Nothing of theirs was ever in it, so leaving it behind is litter for a
    // course they were never really in.
    await db.delete('recordings');
    await db.delete('timetable_slots');

    await ClassPopulator.removeSubject('class-1');

    expect(await db.query('subjects'), isEmpty);
  });

  test('a subject the class still has is untouched', () async {
    await ClassPopulator.removeSubject('class-other');

    expect((await ids('timetable_slots')).length, 2);
    expect((await ids('recordings')).length, 2);
    expect((await ids('class_posts')).length, 1);
  });
}
