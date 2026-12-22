import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_populator.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Taking a subject back out of a phone.
///
/// Runs when a CR deletes a subject, or takes somebody out of one. The hard
/// part is that the student's own work lives in the same folder, and none of
/// it belongs to the class.
void main() {
  sqfliteFfiInit();

  late Database db;

  const at = '2026-10-07T11:00:00';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await RecordingDatabase.createForTesting(db);

    await db.insert('subjects', {
      'id': 'local-1',
      'name': 'Advanced Database Systems',
      'color': '#2e78e6',
      'class_subject_id': 'class-1',
      'created_at': at,
      'updated_at': at,
    });
    // The class's weekly slot, and one the student added themselves.
    for (final (id, weekday, classId) in [
      ('slot-class', 3, 'class-1'),
      ('slot-mine', 5, null),
    ]) {
      await db.insert('timetable_slots', {
        'id': id,
        'subject_id': 'local-1',
        'weekday': weekday,
        'start_minute': 660,
        'end_minute': 750,
        'created_at': at,
        'class_subject_id': classId,
      });
    }
    await db.insert('class_posts', {
      'id': 'post-1',
      'class_subject_id': 'class-1',
      'kind': 'assignment',
      'title': 'Assignment 3',
      'author': 'Sana',
      'created_at': at,
    });
    // One lecture a classmate shared, one this phone recorded.
    await db.insert('recordings', {
      'id': 'shared-1',
      'subject_id': 'local-1',
      'title': 'Wednesday',
      'status': 'completed',
      'created_at': at,
      'updated_at': at,
      'notes_markdown': '## Summary',
      'from_note_id': 'post-x',
      'from_author': 'Ahmed',
    });
    await db.insert('recordings', {
      'id': 'mine-1',
      'subject_id': 'local-1',
      'title': 'My own recording',
      'status': 'completed',
      'created_at': at,
      'updated_at': at,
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
    orderBy: 'id',
  )).map((r) => r['id'] as String).toList();

  /// Without the folder every phone has for recordings with no subject.
  Future<List<Map<String, Object?>>> folders() => db.query(
    'subjects',
    where: 'id <> ?',
    whereArgs: [RecordingDatabase.unsortedSubjectId],
  );

  test('the class takes back only what it gave', () async {
    await ClassPopulator.removeSubject('class-1', notes: true);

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

  test('the notes stay unless they said not to keep them', () async {
    // Also what a phone does by itself when a CR clears the class out, and
    // that is the week before the exams.
    await ClassPopulator.removeSubject('class-1');

    expect(await ids('timetable_slots'), ['slot-mine']);
    expect(await ids('class_posts'), isEmpty);
    expect(await ids('recordings'), ['mine-1', 'shared-1']);
  });

  test('a folder holding their work stays, unlinked', () async {
    // Deleting it would take their own recording with it, which is the app
    // destroying somebody's work over a membership change.
    await ClassPopulator.removeSubject('class-1');

    final subject = (await folders()).single;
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

    expect(await folders(), isEmpty);
  });

  test('a subject the class still has is untouched', () async {
    await ClassPopulator.removeSubject('class-other');

    expect((await ids('timetable_slots')).length, 2);
    expect((await ids('recordings')).length, 2);
    expect((await ids('class_posts')).length, 1);
  });
}
