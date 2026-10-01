import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_models.dart';
import 'package:my_lecto/features/class_space/data/class_populator.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A class someone already had on their own timetable.
///
/// Most students type or import their timetable before their CR sets the
/// class up. When the class then provides the same lecture, keeping both
/// shows it twice and fires two reminders for one class — which is worse than
/// the duplicate, because the second reminder teaches people to ignore them.
void main() {
  sqfliteFfiInit();

  late Database db;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE subjects (id TEXT PRIMARY KEY, name TEXT NOT NULL,
        color TEXT NOT NULL, teacher TEXT, created_at TEXT, updated_at TEXT,
        class_subject_id TEXT)
    ''');
    await db.execute('''
      CREATE TABLE timetable_slots (id TEXT PRIMARY KEY,
        subject_id TEXT NOT NULL, weekday INTEGER NOT NULL,
        start_minute INTEGER NOT NULL, end_minute INTEGER NOT NULL,
        room TEXT, is_lab INTEGER NOT NULL DEFAULT 0,
        remind INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL,
        class_subject_id TEXT)
    ''');
    await db.insert('subjects', {
      'id': 'local-1',
      'name': 'Advanced Database Systems',
      'color': '#2e78e6',
      'class_subject_id': 'class-1',
    });
    RecordingDatabase.overrideForTesting(db);
  });

  tearDown(() async {
    RecordingDatabase.overrideForTesting(null);
    await db.close();
  });

  Future<void> own(int weekday, int start, {String? room}) =>
      db.insert('timetable_slots', {
        'id': 'own-$weekday-$start',
        'subject_id': 'local-1',
        'weekday': weekday,
        'start_minute': start,
        'end_minute': start + 90,
        'room': room,
        'created_at': DateTime.now().toIso8601String(),
      });

  Future<List<Map<String, Object?>>> slots() => db.query(
    'timetable_slots',
    columns: ['weekday', 'start_minute', 'class_subject_id'],
    orderBy: 'weekday, start_minute',
  );

  test('their own copy of the same class gives way to the class\'s', () async {
    await own(3, 510);

    await const ClassPopulator().syncTimetableForTesting([
      const EnrolledSubject(
        subjectId: 'class-1',
        name: 'Advanced Database Systems',
        classId: 'c1',
        className: 'BCS-6A',
        status: EnrolmentStatus.approved,
        slots: [
          ClassSlot(weekday: 3, startMinute: 510, endMinute: 630, room: 'F-11'),
        ],
      ),
    ]);

    final left = await slots();
    expect(left.length, 1, reason: 'one lecture, one reminder');
    expect(
      left.single['class_subject_id'],
      'class-1',
      reason: 'the class\'s copy is the one that keeps updating',
    );
  });

  test('a different class of theirs is left alone', () async {
    // A tutorial they go to that the class does not know about.
    await own(5, 900);

    await const ClassPopulator().syncTimetableForTesting([
      const EnrolledSubject(
        subjectId: 'class-1',
        name: 'Advanced Database Systems',
        classId: 'c1',
        className: 'BCS-6A',
        status: EnrolmentStatus.approved,
        slots: [ClassSlot(weekday: 3, startMinute: 510, endMinute: 630)],
      ),
    ]);

    final left = await slots();
    expect(left.length, 2);
    expect(left.first['weekday'], 3);
    expect(left.last['weekday'], 5, reason: 'theirs, and nothing like it');
  });
}
