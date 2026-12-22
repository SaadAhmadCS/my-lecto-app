import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_models.dart';
import 'package:my_lecto/features/class_space/data/class_offers.dart';
import 'package:my_lecto/features/class_space/data/class_populator.dart';
import 'package:my_lecto/features/class_space/data/enrolment_store.dart';
import 'package:my_lecto/features/class_space/services/class_arrivals.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:my_lecto/features/subjects/data/semesters.dart';
import 'package:my_lecto/features/subjects/data/subject_dao.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The end of a semester, on the phone. What matters: nothing a student has
/// is lost, last semester leaves the lists they use every day, and this
/// semester's subjects never land in last semester's folders.
void main() {
  sqfliteFfiInit();
  late Database db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EnrolmentStore.clear();
    await ClassOffers.clear();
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

  EnrolledSubject subject(
    String id,
    String name, {
    bool lab = false,
    String? endedAs,
    List<ClassSlot> slots = const [],
  }) => EnrolledSubject(
    subjectId: id,
    name: name,
    classId: 'c1',
    className: endedAs == null ? 'BCS-7A' : 'BCS-6A',
    status: EnrolmentStatus.approved,
    isLab: lab,
    slots: endedAs == null ? slots : const [],
    endedAs: endedAs,
    endedAt: endedAs == null ? null : DateTime(2027, 1, 20),
  );

  const monday = ClassSlot(weekday: 1, startMinute: 510, endMinute: 600);

  Future<Populated> sync(
    List<EnrolledSubject> subjects, {
    List<Map<String, Object?>> lectures = const [],
  }) => const ClassPopulator().fill(
    subjects,
    page: (since, limit) async => {
      'v': 2,
      'lectures': lectures,
      'posts': const [],
      'through': '2027-01-31T00:00:00+00:00',
      'more': false,
    },
  );

  Future<Map<String, Object?>> folderOf(String classSubjectId) async =>
      (await db.query(
        'subjects',
        where: 'class_subject_id = ?',
        whereArgs: [classSubjectId],
      )).single;

  Future<int> count(String table, [String? where, List<Object?>? args]) async =>
      (await db.rawQuery(
            'SELECT COUNT(*) AS n FROM $table${where == null ? '' : ' WHERE $where'}',
            args,
          )).single['n']
          as int;

  group('when the CR starts the next semester', () {
    test('a subject that ends is filed away with every lecture, and its '
        'timetable leaves the phone', () async {
      final algebra = subject('la', 'Linear Algebra', slots: [monday]);
      await sync(
        [algebra],
        lectures: [
          {
            'id': 'p1',
            'subject_id': 'la',
            'lecture_date': '2026-10-07',
            'title': 'Eigenvalues',
            'author': 'Ahmed',
            'author_is_me': false,
            'notes': '## Summary\nVectors that keep their direction.',
            'created_at': '2026-10-07T12:00:00+00:00',
          },
        ],
      );
      expect(await count('timetable_slots', 'class_subject_id = ?', ['la']), 1);

      await sync([subject('la', 'Linear Algebra', endedAs: 'BCS-6A')]);

      final folder = await folderOf('la');
      expect(folder['ended_as'], 'BCS-6A');
      expect(folder['ended_at'], isNotNull);
      expect(
        await count('recordings', 'subject_id = ?', [folder['id']]),
        1,
        reason: 'the lecture stays',
      );
      expect(await count('timetable_slots', 'class_subject_id = ?', ['la']), 0);

      final now = await SubjectDao().listSubjects();
      expect(now.map((s) => s['name']), isNot(contains('Linear Algebra')));
      final all = await SubjectDao().listSubjects(past: true);
      final filed = all.singleWhere((s) => s['name'] == 'Linear Algebra');
      expect(filed['endedAs'], 'BCS-6A');
      expect((filed['_count'] as Map)['recordings'], 1);
    });

    test('this semester\'s subject of the same name gets a folder of its '
        'own', () async {
      await sync([subject('ml6', 'Machine Learning')]);
      await sync([subject('ml6', 'Machine Learning', endedAs: 'BCS-6A')]);
      // And one of their own, filed away by hand.
      await db.insert('subjects', {
        'id': 'mine',
        'name': 'Compilers',
        'color': '#000000',
        'created_at': '2026-09-01',
        'updated_at': '2026-09-01',
      });
      await Semesters.fileAway('Fall 2026');

      await sync([
        subject('ml6', 'Machine Learning', endedAs: 'BCS-6A'),
        subject('ml7', 'Machine Learning'),
        subject('cc7', 'Compilers'),
      ]);

      final old = await folderOf('ml6');
      final fresh = await folderOf('ml7');
      expect(fresh['id'], isNot(old['id']));
      expect(fresh['ended_as'], isNull);
      expect(old['ended_as'], 'BCS-6A');

      final compilers = await folderOf('cc7');
      expect(compilers['id'], isNot('mine'));
      final mine = (await db.query(
        'subjects',
        where: 'id = ?',
        whereArgs: ['mine'],
      )).single;
      expect(mine['ended_as'], 'Fall 2026');
      expect(mine['class_subject_id'], isNull);
    });

    test('a lab goes with this semester\'s course, not last semester\'s of '
        'the same name', () async {
      await sync([
        subject('ml6', 'Machine Learning', endedAs: 'BCS-6A'),
        subject('ml6lab', 'Machine Learning Lab', lab: true, endedAs: 'BCS-6A'),
        subject('ml7', 'Machine Learning'),
        subject('ml7lab', 'Machine Learning Lab', lab: true),
      ]);
      expect(
        (await folderOf('ml7lab'))['lab_of'],
        (await folderOf('ml7'))['id'],
      );
      expect(
        (await folderOf('ml6lab'))['lab_of'],
        (await folderOf('ml6'))['id'],
      );
    });

    test('a subject that ended before this phone had it arrives filed, and is '
        'not announced as new', () async {
      final got = await sync([
        subject('la', 'Linear Algebra', endedAs: 'BCS-6A'),
        subject('cc', 'Compilers'),
      ]);
      expect(got.subjects, 1, reason: 'only Compilers is news');
      expect((await folderOf('la'))['ended_as'], 'BCS-6A');
    });

    test(
      'a subject the CR brings back comes back from Past semesters',
      () async {
        await sync([
          subject('la', 'Linear Algebra', slots: [monday]),
        ]);
        await sync([subject('la', 'Linear Algebra', endedAs: 'BCS-6A')]);
        await sync([
          subject('la', 'Linear Algebra', slots: [monday]),
        ]);

        final folder = await folderOf('la');
        expect(folder['ended_as'], isNull);
        expect(folder['ended_at'], isNull);
        expect(
          await count('timetable_slots', 'class_subject_id = ?', ['la']),
          1,
        );
      },
    );
  });

  group('New semester, for their own subjects', () {
    Future<void> own(String id, String name, {String? labOf}) =>
        db.insert('subjects', {
          'id': id,
          'name': name,
          'color': '#000000',
          'lab_of': labOf,
          'created_at': '2026-09-01',
          'updated_at': '2026-09-01',
        });

    Future<void> slot(String id, String subjectId, {String? classId}) =>
        db.insert('timetable_slots', {
          'id': id,
          'subject_id': subjectId,
          'class_subject_id': classId,
          'weekday': 2,
          'start_minute': 600,
          'end_minute': 690,
          'created_at': '2026-09-01',
        });

    test('files their own subjects and clears their classes, and leaves the '
        'class\'s alone', () async {
      await own('os', 'Operating Systems');
      await own('oslab', 'Operating Systems Lab', labOf: 'os');
      await sync([
        subject('la', 'Linear Algebra', slots: [monday]),
      ]);
      await slot('t1', 'os');
      await slot('t2', 'oslab');

      final filed = await Semesters.fileAway('  Fall 2026 ');
      expect(filed, 2);

      final rows = {
        for (final r in await db.query('subjects'))
          r['id'] as String: r['ended_as'],
      };
      expect(rows['os'], 'Fall 2026');
      expect(rows['oslab'], 'Fall 2026');
      expect(rows[RecordingDatabase.unsortedSubjectId], isNull);
      expect((await folderOf('la'))['ended_as'], isNull);

      expect(await count('timetable_slots', 'class_subject_id IS NULL'), 0);
      expect(await count('timetable_slots', 'class_subject_id = ?', ['la']), 1);

      expect(
        await Semesters.fileAway('Spring 2027'),
        0,
        reason: 'nothing left',
      );
    });

    test('a filed subject comes back with its lab', () async {
      await own('os', 'Operating Systems');
      await own('oslab', 'Operating Systems Lab', labOf: 'os');
      await Semesters.fileAway('Fall 2026');

      await Semesters.bringBack('oslab');

      final rows = await db.query('subjects', where: "id IN ('os', 'oslab')");
      expect(rows.map((r) => r['ended_as']), everyElement(isNull));
    });

    test('a name is needed', () async {
      expect(() => Semesters.fileAway('  '), throwsArgumentError);
    });

    test('suggests the semester by the month', () {
      expect(Semesters.suggestName(DateTime(2026, 12, 22)), 'Fall 2026');
      expect(Semesters.suggestName(DateTime(2027, 1, 10)), 'Fall 2026');
      expect(Semesters.suggestName(DateTime(2027, 3, 1)), 'Spring 2027');
      expect(Semesters.suggestName(DateTime(2027, 8, 1)), 'Fall 2027');
    });
  });

  group('the next name', () {
    test('counts the semester on', () {
      expect(nextClassName('BCS-6A'), 'BCS-7A');
      expect(nextClassName('BSCS 6th A'), 'BSCS 7th A');
      expect(nextClassName('Semester 1st'), 'Semester 2nd');
      expect(nextClassName('BS 2ND B'), 'BS 3RD B');
      expect(nextClassName('BCS 10th'), 'BCS 11th');
      expect(nextClassName('BCS 8'), 'BCS 9');
    });

    test('leaves a name with no number alone', () {
      expect(nextClassName('Section A'), 'Section A');
    });
  });

  group('new subjects on offer', () {
    ClassOffer offer(String id, String name) => ClassOffer(
      subjectId: id,
      name: name,
      classId: 'c1',
      className: 'BCS-7A',
    );

    test('are offered until they are taken or turned down', () async {
      await ClassOffers.write([
        offer('a', 'Compilers'),
        offer('b', 'Final Year Project'),
        offer('c', 'Cloud Computing'),
      ]);
      expect(ClassOffers.showing, hasLength(3));

      await ClassOffers.taken(['a']);
      await ClassOffers.notMine(['c']);
      expect(ClassOffers.showing.map((o) => o.name), ['Final Year Project']);

      // Read again, as the app does when it starts.
      expect((await ClassOffers.read()).map((o) => o.subjectId), ['b']);
    });

    test('are announced once each', () async {
      await ClassOffers.write([offer('a', 'Compilers')]);
      expect(await ClassOffers.untold(), hasLength(1));
      expect(await ClassOffers.untold(), isEmpty);

      await ClassOffers.write([offer('a', 'Compilers'), offer('b', 'AI')]);
      expect((await ClassOffers.untold()).map((o) => o.subjectId), ['b']);
    });

    test('are named in the notification', () {
      final six = [
        for (final name in ['Compilers', 'AI', 'Cloud', 'HCI', 'FYP', 'Ethics'])
          offer(name, name),
      ];
      expect(ClassArrivals.offersTitle(six), 'BCS-7A has 6 new subjects');
      expect(
        ClassArrivals.offersBody(six),
        'Compilers, AI and 4 more. Pick yours and you are in straight away.',
      );
      expect(
        ClassArrivals.offersTitle([six.first]),
        'BCS-7A has 1 new subject',
      );
    });
  });

  group('the server\'s answer', () {
    test('an ended subject is read, kept and read back', () {
      final parsed = EnrolledSubject.fromJson({
        'subject_id': 'la',
        'subject': 'Linear Algebra',
        'class_id': 'c1',
        'class_name': 'BCS-7A',
        'status': 'approved',
        'ended_as': 'BCS-6A',
        'ended_at': '2027-01-20T10:00:00+00:00',
        'slots': const [],
      })!;
      expect(parsed.isEnded, isTrue);
      expect(parsed.endedAs, 'BCS-6A');
      final again = EnrolledSubject.fromJson(parsed.toJson())!;
      expect(again.endedAs, 'BCS-6A');
      expect(again.endedAt, parsed.endedAt);

      final running = EnrolledSubject.fromJson({
        'subject_id': 'cc',
        'subject': 'Compilers',
        'class_id': 'c1',
        'status': 'approved',
        'ended_as': null,
      })!;
      expect(running.isEnded, isFalse);
    });

    test('an offer and a class preview are read', () {
      final o = ClassOffer.fromJson({
        'subject_id': 'cc',
        'subject': ' Compilers ',
        'class_id': 'c1',
        'class_name': 'BCS-7A',
        'is_lab': false,
      })!;
      expect(o.name, 'Compilers');
      expect(ClassOffer.fromJson({'subject': 'x'}), isNull);

      final preview = ClassPreview.fromJson({
        'id': 'c1',
        'name': 'BCS-7A',
        'member': true,
        'subjects': const [],
      })!;
      expect(preview.member, isTrue);
    });
  });
}
