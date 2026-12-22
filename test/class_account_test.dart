import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_account.dart';
import 'package:my_lecto/features/class_space/data/class_models.dart';
import 'package:my_lecto/features/class_space/data/class_populator.dart';
import 'package:my_lecto/features/class_space/data/class_server.dart';
import 'package:my_lecto/features/class_space/data/enrolment_store.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Deleting the class account, on the phone. Google Play requires the button;
/// what matters here is that pressing it never costs a student a lecture.
void main() {
  sqfliteFfiInit();
  late Database db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EnrolmentStore.clear();
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await RecordingDatabase.createForTesting(db);
    RecordingDatabase.overrideForTesting(db);
  });

  tearDown(() async {
    RecordingDatabase.overrideForTesting(null);
    await db.close();
  });

  const networks = EnrolledSubject(
    subjectId: 'class-cn',
    name: 'Computer Networks',
    classId: 'c1',
    className: 'BCS-6A',
    status: EnrolmentStatus.approved,
    slots: [ClassSlot(weekday: 3, startMinute: 660, endMinute: 750)],
  );

  /// A phone in BCS-6A with one lecture the class shared and one it recorded.
  Future<void> inTheClass() async {
    await EnrolmentStore.write([networks]);
    await const ClassPopulator().fill(
      [networks],
      page: (since, limit) async => {
        'v': 2,
        'lectures': [
          {
            'id': 'p1',
            'subject_id': 'class-cn',
            'subject': 'Computer Networks',
            'lecture_date': '2026-10-07',
            'title': 'Routing',
            'author': 'Ahmed',
            'author_is_me': false,
            'notes': '## Summary\nHow packets find their way.',
            'minutes': 75,
            'created_at': '2026-10-07T12:00:00+00:00',
          },
        ],
        'posts': const [],
        'through': '2026-10-31T00:00:00+00:00',
        'more': false,
      },
    );
    final folder = (await db.query(
      'subjects',
      where: 'class_subject_id = ?',
      whereArgs: ['class-cn'],
    )).single['id'];
    await db.insert('recordings', {
      'id': 'mine',
      'subject_id': folder,
      'title': 'My own recording',
      'status': 'completed',
      'total_duration_ms': 60000,
      'created_at': '2026-10-08T09:00:00',
      'updated_at': '2026-10-08T09:00:00',
      'notes_markdown': '## Summary\nMine.',
    });
  }

  Future<int> count(String table) async =>
      (await db.rawQuery('SELECT COUNT(*) AS n FROM $table')).single['n']!
          as int;

  test('the class comes off the phone and every lecture stays', () async {
    await inTheClass();
    expect(await count('timetable_slots'), greaterThan(0));
    expect(await count('recordings'), 2);

    await ClassAccount.delete(server: () async {});

    expect(await count('timetable_slots'), 0);
    // Their own recording and the one the class shared, both still here.
    final kept = await db.query('recordings', orderBy: 'id');
    expect(kept.map((r) => r['id']), containsAll(['mine']));
    expect(kept, hasLength(2));
    expect(
      (await db.query('subjects')).where((s) => s['class_subject_id'] != null),
      isEmpty,
    );
    expect(EnrolmentStore.cached, isEmpty);
  });

  test('joining again later reads the class from the beginning', () async {
    await inTheClass();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), contains('classFeedSince.v2'));

    await ClassAccount.delete(server: () async {});

    expect(prefs.getKeys(), isNot(contains('classFeedSince.v2')));
    expect(prefs.getKeys(), isNot(contains('classFeedSubjects')));
  });

  test('when the server refuses, nothing on the phone changes', () async {
    await inTheClass();
    final slots = await count('timetable_slots');

    await expectLater(
      ClassAccount.delete(
        server: () async => throw const ClassError(
          'You are the only CR of BCS-6A. Make someone else a CR first.',
        ),
      ),
      throwsA(
        isA<ClassError>().having((e) => e.message, 'message', contains('CR')),
      ),
    );

    expect(await count('timetable_slots'), slots);
    expect(await count('recordings'), 2);
    expect(EnrolmentStore.cached.single.subjectId, 'class-cn');
  });
}
