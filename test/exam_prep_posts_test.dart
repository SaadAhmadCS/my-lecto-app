import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/exam_prep/exam_prep_service.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Exam prep, run against the database a phone really has.
///
/// It used to read a table the app had already dropped, so "Send to my AI"
/// failed for every student, with or without a class. The pack's own tests
/// passed the whole time: they hand the posts in, and never asked the
/// database for them.
void main() {
  sqfliteFfiInit();

  late Database db;

  setUp(() async {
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

  Future<void> subject(String id, String name, {String? classSubject}) =>
      db.insert('subjects', {
        'id': id,
        'name': name,
        'class_subject_id': classSubject,
        'created_at': '2026-09-01T00:00:00',
        'updated_at': '2026-09-01T00:00:00',
      });

  var posts = 0;
  Future<void> post({
    required String classSubject,
    String? subjectId,
    String? subjectName,
    String kind = 'notice',
    String title = 'Room change',
    String? body,
    String? dueAt,
    String createdAt = '2026-09-20T10:00:00',
  }) => db.insert('class_posts', {
    'id': 'post-${posts++}',
    'class_subject_id': classSubject,
    'subject_id': subjectId,
    'subject_name': subjectName,
    'kind': kind,
    'title': title,
    'body': body,
    'due_at': dueAt,
    'author': 'Saad (CR)',
    'created_at': createdAt,
  });

  test('a student with no class gets an empty list, not an error', () async {
    await subject('s-ml', 'Machine Learning');

    expect(await ExamPrepService.classPosts('s-ml'), isEmpty);
  });

  test('what the CR posted to this course comes back, oldest first', () async {
    await subject('s-ml', 'Machine Learning', classSubject: 'class-ml');
    await post(
      classSubject: 'class-ml',
      subjectId: 's-ml',
      kind: 'quiz',
      title: 'Quiz 2',
      body: 'Chapters 3 and 4',
      dueAt: '2026-10-06',
      createdAt: '2026-09-29T20:20:00',
    );
    await post(
      classSubject: 'class-ml',
      subjectId: 's-ml',
      title: 'Lab moved to Friday',
      createdAt: '2026-09-21T09:00:00',
    );

    final got = await ExamPrepService.classPosts('s-ml');

    expect(got.map((p) => p.title), ['Lab moved to Friday', 'Quiz 2']);
    final quiz = got.last;
    expect(quiz.kind, 'quiz');
    expect(quiz.author, 'Saad (CR)');
    expect(quiz.body, 'Chapters 3 and 4');
    expect(quiz.dueAt, DateTime(2026, 10, 6));
  });

  test('another course\'s posts stay out of the pack', () async {
    await subject('s-ml', 'Machine Learning', classSubject: 'class-ml');
    await subject('s-ca', 'Computer Architecture', classSubject: 'class-ca');
    await post(classSubject: 'class-ca', subjectId: 's-ca', title: 'Quiz 1');

    expect(await ExamPrepService.classPosts('s-ml'), isEmpty);
  });

  test('found through the class subject when not yet filed here', () async {
    // The folder was made from the class, but this post arrived before the
    // phone linked it to a folder.
    await subject('s-ml', 'ML', classSubject: 'class-ml');
    await post(
      classSubject: 'class-ml',
      title: 'Assignment 1',
      kind: 'assignment',
    );

    final got = await ExamPrepService.classPosts('s-ml');

    expect(got.single.title, 'Assignment 1');
  });

  test('a folder the student made matches the course by its name', () async {
    await subject('s-own', '  machine learning ');
    await post(classSubject: 'class-ml', subjectName: 'Machine Learning');

    expect(await ExamPrepService.classPosts('s-own'), hasLength(1));
  });

  test('a post filed under another folder is not matched by name', () async {
    // Two folders called the same: the post belongs to the one it was filed
    // under, not to both.
    await subject('s-ml', 'Machine Learning', classSubject: 'class-ml');
    await subject('s-copy', 'Machine Learning');
    await post(
      classSubject: 'class-ml',
      subjectId: 's-ml',
      subjectName: 'Machine Learning',
    );

    expect(await ExamPrepService.classPosts('s-copy'), isEmpty);
  });

  test('a quiz the CR posted is one to prepare for', () async {
    // The Quizzes list shows class quizzes and opens exam prep for them; the
    // picker only knew the ones lectures mentioned, so it quietly prepared
    // the student for a different quiz.
    final exams = ExamPrepService.announcedExams(
      const [],
      posted: [
        PostedNote(
          author: 'Saad (CR)',
          kind: 'quiz',
          title: 'Quiz 2',
          body: 'Chapters 3 and 4',
          postedAt: DateTime(2026, 9, 29),
          dueAt: DateTime(2026, 10, 6),
        ),
        PostedNote(
          author: 'Saad (CR)',
          kind: 'assignment',
          title: 'Assignment 3',
          body: '',
          postedAt: DateTime(2026, 9, 29),
          dueAt: DateTime(2026, 10, 2),
        ),
      ],
      now: DateTime(2026, 10, 1),
    );

    expect(exams.map((e) => e.title), ['Quiz 2']);
    expect(exams.single.date, DateTime(2026, 10, 6));
    expect(exams.single.details, 'Chapters 3 and 4');
  });
}
