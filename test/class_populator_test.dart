import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_models.dart';
import 'package:my_lecto/features/class_space/data/class_populator.dart';
import 'package:my_lecto/features/class_space/data/class_posts_dao.dart';
import 'package:my_lecto/features/class_space/data/enrolment_store.dart';
import 'package:my_lecto/features/recording/data/local/recording_dao.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A phone and its class, run against the real database.
///
/// Every test here is something that would otherwise cost a student a lecture:
/// one of their own deleted, one of the class's never delivered, or their own
/// notes replaced.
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

  const algebra = EnrolledSubject(
    subjectId: 'class-la',
    name: 'Linear Algebra',
    classId: 'c1',
    className: 'BCS-6A',
    status: EnrolmentStatus.approved,
    // Twice on a Monday, as BCS-6A really has it.
    slots: [
      ClassSlot(weekday: 1, startMinute: 510, endMinute: 600, room: 'G-09'),
      ClassSlot(weekday: 1, startMinute: 810, endMinute: 900, room: 'G-11'),
    ],
  );
  const networks = EnrolledSubject(
    subjectId: 'class-cn',
    name: 'Computer Networks',
    classId: 'c1',
    className: 'BCS-6A',
    status: EnrolmentStatus.approved,
    slots: [ClassSlot(weekday: 3, startMinute: 660, endMinute: 750)],
  );

  /// Networks, meeting at other times.
  EnrolledSubject networksAt(List<ClassSlot> slots, {String? name}) =>
      EnrolledSubject(
        subjectId: 'class-cn',
        name: name ?? 'Computer Networks',
        classId: 'c1',
        className: 'BCS-6A',
        status: EnrolmentStatus.approved,
        slots: slots,
      );

  Map<String, dynamic> lecture(
    String id, {
    String subject = 'class-cn',
    String date = '2026-10-07', // a Wednesday
    String title = 'Routing',
    String notes = '## Summary\nHow packets find their way.',
    String createdAt = '2026-10-07T12:00:00+00:00',
    int? startMinute,
  }) => {
    'id': id,
    'subject_id': subject,
    'subject': 'Computer Networks',
    'lecture_date': date,
    'title': title,
    'author': 'Ahmed',
    'author_is_me': false,
    'notes': notes,
    'minutes': 75,
    'created_at': createdAt,
    'start_minute': ?startMinute,
  };

  Map<String, dynamic> post(
    String id, {
    String kind = 'assignment',
    String title = 'Assignment 3',
    String? editedAt,
    String? createdAt,
  }) => {
    'id': id,
    'subject_id': 'class-cn',
    'subject': 'Computer Networks',
    'kind': kind,
    'title': title,
    'body': 'On paper',
    'due_at': '2026-10-20T07:00:00+00:00',
    'author': 'Sana',
    'created_at': createdAt ?? DateTime.now().toUtc().toIso8601String(),
    'edited_at': editedAt,
  };

  /// One run in which the server has exactly these things to say.
  Future<Populated> sync(
    List<EnrolledSubject> approved, {
    List<Map<String, dynamic>> lectures = const [],
    List<Map<String, dynamic>> posts = const [],
    List<String> gone = const [],
  }) => const ClassPopulator().fill(
    approved,
    page: (since, limit) async => {
      'v': 2,
      'lectures': lectures,
      'posts': posts,
      'gone': [
        for (final id in gone) {'id': id},
      ],
      'through': '2026-10-31T00:00:00+00:00',
      'more': false,
    },
  );

  Future<Map<String, Object?>> folder(String classSubjectId) async =>
      (await db.query(
        'subjects',
        where: 'class_subject_id = ?',
        whereArgs: [classSubjectId],
      )).single;

  Future<String> folderId(String classSubjectId) async =>
      (await folder(classSubjectId))['id'] as String;

  /// A lecture recorded on this phone.
  Future<void> recorded(
    String id,
    String subjectId,
    String at, {
    String? notes,
    String title = 'Computer Networks · Wed 7 Oct',
    int minutes = 75,
  }) async {
    await db.insert('recordings', {
      'id': id,
      'subject_id': subjectId,
      'title': title,
      'status': 'completed',
      'total_duration_ms': minutes * 60000,
      'created_at': at,
      'updated_at': at,
      'notes_markdown': notes,
    });
    await db.insert('audio_chunks', {
      'id': '$id-chunk',
      'recording_id': id,
      'sequence_number': 0,
      'file_path': '/x/$id/chunk_000.m4a',
      'created_at': at,
    });
  }

  Future<Map<String, Object?>> row(String id) async =>
      (await db.query('recordings', where: 'id = ?', whereArgs: [id])).single;

  Future<List<Map<String, Object?>>> lectures() =>
      db.query('recordings', orderBy: 'created_at');

  Future<List<Map<String, Object?>>> slots() =>
      db.query('timetable_slots', orderBy: 'weekday, start_minute');

  group('a lecture this phone recorded is never deleted', () {
    setUp(() async {
      await sync([networks]);
      await recorded('mine', await folderId('class-cn'), '2026-10-07T11:03:00');
    });

    test('when the class fills in its notes, then loses the subject', () async {
      await sync([networks], lectures: [lecture('p1')]);
      expect((await row('mine'))['from_note_id'], 'p1');

      await sync([]);

      expect((await row('mine'))['notes_markdown'], contains('packets'));
      expect(await db.query('audio_chunks'), hasLength(1));
    });

    test('when they leave and want the class\'s notes gone too', () async {
      await sync(
        [networks],
        lectures: [
          lecture('p1'),
          lecture('p2', date: '2026-10-14'),
        ],
      );
      expect(await lectures(), hasLength(2));

      await ClassPopulator.removeSubject('class-cn', notes: true);

      expect(
        (await lectures()).map((r) => r['id']),
        ['mine'],
        reason: 'the one they only read goes, the one they recorded stays',
      );
      expect(await db.query('audio_chunks'), hasLength(1));
    });

    test('when whoever shared the notes takes them back', () async {
      await sync([networks], lectures: [lecture('p1')]);
      await sync([networks], gone: ['p1']);

      final after = await row('mine');
      expect(
        after['notes_markdown'],
        isNull,
        reason: 'only the notes were the class\'s',
      );
      expect(after['from_note_id'], isNull);
      expect(await db.query('audio_chunks'), hasLength(1));
    });
  });

  group('the notes a student already has', () {
    test('stay when the CR clears the class out', () async {
      await sync([networks], lectures: [lecture('p1')], posts: [post('a1')]);

      await sync([]);

      expect((await lectures()).single['notes_markdown'], contains('packets'));
      expect(
        await slots(),
        isEmpty,
        reason: 'nobody wants a reminder for a class that is over',
      );
      expect(await db.query('class_posts'), isEmpty);
      final subject = (await db.query(
        'subjects',
        where: 'name = ?',
        whereArgs: ['Computer Networks'],
      )).single;
      expect(subject['class_subject_id'], isNull);
    });

    test('are not replaced once they paste their own over them', () async {
      await sync([networks], lectures: [lecture('p1')]);
      final id = (await lectures()).single['id'] as String;
      await RecordingDao().saveNotes(id: id, notesMarkdown: '## Mine\nBetter.');

      await sync(
        [networks],
        lectures: [lecture('p1', notes: '## Summary\nA correction.')],
      );
      expect((await row(id))['notes_markdown'], '## Mine\nBetter.');

      // And taking the class's version back does not take theirs.
      await sync([networks], gone: ['p1']);
      expect((await row(id))['notes_markdown'], '## Mine\nBetter.');
    });

    test('keep their ticks when the class corrects them', () async {
      const before = '## Tasks\n- [ ] Read chapter 4\n- [ ] Finish lab 2';
      await sync([networks], lectures: [lecture('p1', notes: before)]);
      final id = (await lectures()).single['id'] as String;
      await RecordingDao().updateNotesMarkdown(
        id: id,
        notesMarkdown: '## Tasks\n- [x] Read chapter 4\n- [ ] Finish lab 2',
      );

      final again = await sync(
        [networks],
        lectures: [lecture('p1', notes: '$before\n- [ ] Revise chapter 5')],
      );

      final notes = (await row(id))['notes_markdown'] as String;
      expect(notes, contains('- [x] Read chapter 4'));
      expect(notes, contains('- [ ] Finish lab 2'));
      expect(notes, contains('- [ ] Revise chapter 5'));
      expect(again.changed, isTrue);
      expect(again.lectures, 0, reason: 'a correction is not a new lecture');
    });

    test('never arrive with somebody else\'s ticks in them', () async {
      await sync(
        [networks],
        lectures: [lecture('p1', notes: '## Tasks\n- [x] Read chapter 4')],
      );
      expect(
        (await lectures()).single['notes_markdown'],
        contains('- [ ] Read chapter 4'),
      );
    });
  });

  group('reading the class from the beginning again', () {
    test('changes nothing that is already right', () async {
      final all = [lecture('p1'), lecture('p2', date: '2026-10-14')];
      final posted = [post('a1')];
      final first = await sync([networks], lectures: all, posts: posted);
      expect(first.lectures, 2);
      expect(first.posts, 1);
      final before = await lectures();

      await ClassPopulator.forgetWhereWeGotTo();
      final second = await sync([networks], lectures: all, posts: posted);

      expect(second.anything, isFalse);
      expect(second.changed, isFalse);
      expect(await lectures(), before);
    });

    test('does not bring back a lecture they deleted', () async {
      await sync([networks], lectures: [lecture('p1')]);
      await RecordingDao().deleteRecording(
        (await lectures()).single['id'] as String,
      );

      await sync([networks], lectures: [lecture('p1')]);
      expect(await lectures(), isEmpty);

      // Unless they ask for it.
      expect(await ClassPopulator.undelete('class-cn'), 1);
      await sync([networks], lectures: [lecture('p1')]);
      expect(await lectures(), hasLength(1));
    });

    test('does not put a title they changed back', () async {
      await sync([networks], lectures: [lecture('p1')]);
      final id = (await lectures()).single['id'] as String;
      await RecordingDao().updateRecordingDetails(id: id, title: 'EXAM TOPIC');

      await sync([networks], lectures: [lecture('p1')]);
      expect((await row(id))['title'], 'EXAM TOPIC');
    });
  });

  group('nothing the class shared is skipped', () {
    test('a subject approved late brings its whole term with it', () async {
      final asked = <String?>[];
      Future<Populated> run(List<EnrolledSubject> approved) =>
          const ClassPopulator().fill(
            approved,
            page: (since, limit) async {
              asked.add(since);
              return {
                'v': 2,
                'lectures': const [],
                'posts': const [],
                'through': 'mark',
                'more': false,
              };
            },
          );

      await run([networks]);
      await run([networks]);
      // The new subject's older lectures are all behind the mark.
      await run([networks, algebra]);
      await run([networks, algebra]);

      expect(asked, [null, 'mark', null, 'mark']);
    });

    test('leaving a subject and coming back reads it again', () async {
      await sync([networks], lectures: [lecture('p1')]);
      await ClassPopulator.removeSubject('class-cn', notes: true);
      expect(await lectures(), isEmpty);

      await sync([networks], lectures: [lecture('p1')]);
      expect(await lectures(), hasLength(1));
    });

    test('an old server\'s mark does not step over waiting lectures', () {
      // A full page of lectures sent, more behind them, and one announcement
      // from yesterday: the server says "through yesterday".
      expect(
        ClassPopulator.markOf({
          'lectures': [
            lecture('p1', createdAt: '2026-09-01T00:00:00+00:00'),
            lecture('p2', createdAt: '2026-09-20T00:00:00+00:00'),
          ],
          'through': '2026-12-20T00:00:00+00:00',
          'more': true,
        }),
        '2026-09-20T00:00:00+00:00',
      );
      // The updated server works this out itself.
      expect(
        ClassPopulator.markOf({
          'v': 2,
          'lectures': [lecture('p1')],
          'through': '2026-09-25T00:00:00+00:00',
          'more': true,
        }),
        '2026-09-25T00:00:00+00:00',
      );
    });

    test('a page lost to a bad connection is asked for again', () async {
      Map<String, dynamic> pageOf(int n, {required bool more}) => {
        'v': 2,
        'lectures': [
          lecture('p$n', date: '2026-10-${(n * 7).toString().padLeft(2, '0')}'),
        ],
        'through': 'mark-$n',
        'more': more,
      };

      final dropped = await const ClassPopulator().fill(
        [networks],
        page: (since, limit) async {
          if (since == null) return pageOf(1, more: true);
          throw Exception('no signal');
        },
      );
      expect(dropped.lectures, 1);

      final rest = await const ClassPopulator().fill(
        [networks],
        page: (since, limit) async =>
            since == 'mark-1' ? pageOf(2, more: true) : pageOf(3, more: false),
      );
      expect(rest.lectures, 2);
      expect(await lectures(), hasLength(3));
    });

    test('a page that never moves on does not go round for ever', () async {
      var asked = 0;
      await const ClassPopulator().fill(
        [networks],
        page: (since, limit) async {
          asked++;
          return {'v': 2, 'lectures': const [], 'through': 'x', 'more': true};
        },
      );
      expect(asked, 2);
    });

    test('one unreadable lecture does not lose the ones after it', () async {
      await sync(
        [networks],
        lectures: [
          {'id': 'broken', 'subject_id': 'class-cn', 'notes': null},
          lecture('p1'),
        ],
      );
      expect(await lectures(), hasLength(1));
    });
  });

  group('a subject that meets twice in a day', () {
    setUp(() => sync([algebra]));

    test('puts each class\'s notes on the right recording', () async {
      final id = await folderId('class-la');
      await recorded('morning', id, '2026-10-05T08:31:00');
      await recorded('afternoon', id, '2026-10-05T13:29:00');

      await sync(
        [algebra],
        lectures: [
          lecture(
            'pm',
            subject: 'class-la',
            date: '2026-10-05',
            startMinute: 812,
            notes: '## Summary\nEigenvalues.',
          ),
          lecture(
            'am',
            subject: 'class-la',
            date: '2026-10-05',
            startMinute: 509,
            notes: '## Summary\nMatrices.',
          ),
        ],
      );

      expect((await row('morning'))['notes_markdown'], contains('Matrices'));
      expect(
        (await row('afternoon'))['notes_markdown'],
        contains('Eigenvalues'),
      );
      expect(await lectures(), hasLength(2));
    });

    test('still delivers the class they missed', () async {
      // They were at the morning one, and made their own notes from it.
      await recorded(
        'morning',
        await folderId('class-la'),
        '2026-10-05T08:31:00',
        notes: '## Mine',
      );

      await sync(
        [algebra],
        lectures: [
          lecture(
            'pm',
            subject: 'class-la',
            date: '2026-10-05',
            startMinute: 812,
          ),
        ],
      );
      expect(await lectures(), hasLength(2));
    });

    test('adds rather than guesses when nobody says which it was', () async {
      await recorded(
        'morning',
        await folderId('class-la'),
        '2026-10-05T08:31:00',
      );
      await sync(
        [algebra],
        lectures: [lecture('p', subject: 'class-la', date: '2026-10-05')],
      );
      expect((await row('morning'))['notes_markdown'], isNull);
      expect(await lectures(), hasLength(2));
    });
  });

  group('one they recorded themselves', () {
    test('takes the class\'s title only if the app made theirs up', () async {
      await sync([networks]);
      final id = await folderId('class-cn');
      await recorded('auto', id, '2026-10-07T11:00:00');
      await recorded('named', id, '2026-10-14T11:00:00', title: 'BGP day');

      await sync(
        [networks],
        lectures: [
          lecture('p1'),
          lecture('p2', date: '2026-10-14'),
        ],
      );
      expect((await row('auto'))['title'], 'Routing');
      expect((await row('named'))['title'], 'BGP day');
    });

    test('the longest of several is the lecture', () async {
      await sync([networks]);
      final id = await folderId('class-cn');
      await recorded('false-start', id, '2026-10-07T11:00:00', minutes: 1);
      await recorded('real', id, '2026-10-07T11:02:00', minutes: 70);

      await sync([networks], lectures: [lecture('p1')]);
      expect((await row('real'))['from_note_id'], 'p1');
      expect((await row('false-start'))['from_note_id'], isNull);
    });

    test('which titles count as made up', () {
      for (final title in [
        'Recording 7/10 9:05',
        'Linear Algebra · Mon 5 Oct',
        'Advance Database (Lab) · Fri 16 Oct',
        '',
      ]) {
        expect(ClassPopulator.isAutomaticTitle(title), isTrue, reason: title);
      }
      for (final title in [
        'BGP day',
        'Recording of the guest talk',
        'Quiz · Mon',
      ]) {
        expect(ClassPopulator.isAutomaticTitle(title), isFalse, reason: title);
      }
    });
  });

  group('the timetable', () {
    test('keeps the same rows from one launch to the next', () async {
      // A reminder already waiting in Android carries the row's id. New ids
      // every launch meant tapping it recorded nothing.
      await sync([networks, algebra]);
      final before = await slots();
      final again = await sync([networks, algebra]);
      expect(await slots(), before);
      expect(again.changed, isFalse);
    });

    test('a reminder they turned off stays off', () async {
      await sync([networks]);
      await db.update('timetable_slots', {'remind': 0});

      await sync([networks]);
      expect((await slots()).single['remind'], 0);

      // Even when the CR moves the class to another room and hour.
      await sync([
        networksAt(const [
          ClassSlot(weekday: 3, startMinute: 720, endMinute: 810, room: 'F-02'),
        ]),
      ]);
      final slot = (await slots()).single;
      expect(slot['start_minute'], 720);
      expect(slot['room'], 'F-02');
      expect(slot['remind'], 0);
    });

    test('a class they hid stays hidden, but a new day is shown', () async {
      await sync([networks]);
      await db.update('timetable_slots', {'hidden': 1});
      await sync([networks]);
      expect((await slots()).single['hidden'], 1);

      await sync([
        networksAt(const [
          ClassSlot(weekday: 4, startMinute: 660, endMinute: 750),
        ]),
      ]);
      expect(
        (await slots()).single['hidden'],
        0,
        reason: 'they have never said they do not go on Thursdays',
      );
    });

    test('a class dropped by the CR goes', () async {
      await sync([
        networksAt(const [
          ClassSlot(weekday: 3, startMinute: 660, endMinute: 750),
          ClassSlot(weekday: 5, startMinute: 660, endMinute: 750),
        ]),
      ]);
      expect(await slots(), hasLength(2));
      await sync([networks]);
      expect((await slots()).single['weekday'], 3);
    });
  });

  group('subjects', () {
    test('one they renamed keeps their name', () async {
      await sync([networks]);
      await db.update(
        'subjects',
        {'name': 'CN'},
        where: 'class_subject_id = ?',
        whereArgs: ['class-cn'],
      );
      await sync([networks]);
      expect((await folder('class-cn'))['name'], 'CN');
    });

    test('one the CR corrects is corrected here', () async {
      await sync([networks]);
      await sync([networksAt(networks.slots, name: 'Data Communication')]);
      expect((await folder('class-cn'))['name'], 'Data Communication');
    });

    test('a lab with its course\'s name gets a folder of its own', () async {
      const lab = EnrolledSubject(
        subjectId: 'class-cn-lab',
        name: 'Computer Networks',
        classId: 'c1',
        className: 'BCS-6A',
        status: EnrolmentStatus.approved,
        isLab: true,
      );
      await sync([lab, networks]);
      final row = await folder('class-cn-lab');
      expect(row['name'], 'Computer Networks Lab');
      expect(row['lab_of'], await folderId('class-cn'));

      final again = await sync([lab, networks]);
      expect(again.changed, isFalse);
    });

    test('theirs with the same name is used, not doubled', () async {
      await db.insert('subjects', {
        'id': 'own',
        'name': 'computer networks ',
        'color': '#123456',
        'created_at': 'x',
        'updated_at': 'x',
      });
      await recorded('mine', 'own', '2026-10-01T11:00:00');
      final result = await sync([networks]);
      expect(result.subjects, 0);
      expect(await folderId('class-cn'), 'own');
    });
  });

  group('announcements', () {
    test('a tick survives an edit, and the edit is news again', () async {
      await sync([networks], posts: [post('a1')]);
      await const ClassPostsDao().setDone('a1', true);
      await const ClassPostsDao().markAllSeen();

      await sync(
        [networks],
        posts: [
          post(
            'a1',
            title: 'Assignment 3 (corrected)',
            editedAt: '2026-10-08T00:00:00+00:00',
          ),
        ],
      );
      final after = (await const ClassPostsDao().all()).single;
      expect(after.title, 'Assignment 3 (corrected)');
      expect(after.done, isTrue);
      expect(
        (await const ClassPostsDao().all()).where((p) => !p.seen),
        hasLength(1),
      );
    });

    test('one the CR deletes goes', () async {
      await sync([networks], posts: [post('a1'), post('a2')]);
      final result = await sync([networks], gone: ['a1']);
      expect((await const ClassPostsDao().all()).map((p) => p.id), ['a2']);
      expect(result.changed, isTrue);
      expect(result.anything, isFalse);
    });

    test('old news is not news to somebody who has just joined', () async {
      final monthAgo = DateTime.now().subtract(const Duration(days: 30));
      await sync(
        [networks],
        posts: [
          post('old', createdAt: monthAgo.toUtc().toIso8601String()),
          post('new'),
        ],
      );
      expect(
        (await const ClassPostsDao().all()).where((p) => !p.seen),
        hasLength(1),
      );
    });
  });

  test('a phone the server has forgotten keeps its class for now', () async {
    await EnrolmentStore.write([networks], owner: 'user-1');
    await sync([networks], lectures: [lecture('p1')]);

    // Signed in again, as somebody new, and asked for the same subject.
    const waiting = EnrolledSubject(
      subjectId: 'class-cn',
      name: 'Computer Networks',
      classId: 'c1',
      className: 'BCS-6A',
      status: EnrolmentStatus.waiting,
    );
    await EnrolmentStore.write([waiting], owner: 'user-2');
    await sync([]);
    expect(await slots(), hasLength(1));
    expect(await lectures(), hasLength(1));

    // Let in, and later taken out: now it goes like anybody else's.
    await EnrolmentStore.write([networks], owner: 'user-2');
    await sync([networks]);
    await EnrolmentStore.write([], owner: 'user-2');
    await sync([]);
    expect(await slots(), isEmpty);
    expect(await lectures(), hasLength(1));
  });
  group('a classmate\'s transcript', () {
    test('does not come into this phone with their notes', () async {
      await sync(
        [networks],
        lectures: [
          lecture(
            'p1',
            notes:
                '## Summary\nHow packets find their way.\n\n'
                '## Transcript\nGood morning everyone, today routing.',
          ),
        ],
      );
      final notes = (await lectures()).single['notes_markdown'] as String;
      expect(notes, contains('How packets find their way.'));
      expect(notes, isNot(contains('Good morning')));
    });
  });
}
