import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/utils/calendar_days.dart';
import 'package:my_lecto/features/class_space/data/class_posts_dao.dart';
import 'package:my_lecto/features/class_space/data/enrolment_store.dart';
import 'package:my_lecto/features/home/data/home_digest.dart';
import 'package:my_lecto/features/home/presentation/screens/calendar_screen.dart';
import 'package:my_lecto/features/home/presentation/screens/home_screen.dart';
import 'package:my_lecto/features/home/presentation/screens/quizzes_screen.dart';
import 'package:my_lecto/features/home/presentation/screens/tasks_screen.dart';
import 'package:my_lecto/features/recording/data/local/recording_dao.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:my_lecto/features/recording/data/local/recording_feed.dart';
import 'package:my_lecto/features/subjects/data/subject_dao.dart';
import 'package:my_lecto/features/timetable/data/timetable_dao.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// What the class and the lectures put on Home, from the real database to the
/// real screens.
///
/// An assignment a CR posted could never be ticked off, and "tomorrow's class
/// is cancelled" was shown nowhere in the app at all.
void main() {
  sqfliteFfiInit();

  late Database db;
  final dao = RecordingDao();
  final builder = HomeDigestBuilder(
    dao: dao,
    feed: RecordingFeed(),
    subjects: SubjectDao(),
  );

  final today = DateTime.now();
  DateTime inDays(int days) =>
      DateTime(today.year, today.month, today.day + days, 10);
  String iso(int days) => inDays(days).toIso8601String().substring(0, 10);

  Future<void> openDatabase() async {
    SharedPreferences.setMockInitialValues({'user_name': 'Saad'});
    await EnrolmentStore.clear();
    HomeDigestBuilder.forgetParsed();
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await RecordingDatabase.createForTesting(db);
    RecordingDatabase.overrideForTesting(db);
    await db.insert('subjects', {
      'id': 'db',
      'name': 'Database Systems',
      'color': '#5244e3',
      'created_at': '2026-01-01',
      'updated_at': '2026-01-01',
    });
  }

  setUp(openDatabase);
  tearDown(() async {
    RecordingDatabase.overrideForTesting(null);
    await db.close();
  });

  Future<void> lecture(
    String id,
    String notes, {
    int day = 0,
    String subject = 'db',
    String? fromNote,
  }) => db.insert('recordings', {
    'id': id,
    'subject_id': subject,
    'title': 'Lecture $id',
    'status': 'completed',
    'notes_markdown': notes,
    'created_at': inDays(day).toIso8601String(),
    'updated_at': inDays(day).toIso8601String(),
    'from_note_id': fromNote,
  });

  Future<void> post(
    String id, {
    String kind = 'assignment',
    String title = 'Assignment 3',
    String? body,
    int? due,
    int day = 0,
    int seen = 0,
  }) => db.insert('class_posts', {
    'id': id,
    'class_subject_id': 'class-db',
    'subject_id': 'db',
    'subject_name': 'Database Systems',
    'kind': kind,
    'title': title,
    'body': body,
    'due_at': due == null ? null : inDays(due).toIso8601String(),
    'author': 'Sana Tariq',
    'created_at': inDays(day).toIso8601String(),
    'seen': seen,
  });

  Future<String> notesOf(String id) async =>
      (await dao.getNotes(id))!.notesMarkdown;

  group('ticking off what the CR posted', () {
    test('works, and can be undone', () async {
      await post('p1', due: 3);

      var digest = await builder.build();
      expect(digest.openTaskCount, 1);
      expect(await builder.toggleTask(digest.tasks.single), isTrue);

      digest = await builder.build();
      expect(digest.tasks.single.done, isTrue);
      expect(digest.openTaskCount, 0);
      // Finished work is not still coming up.
      expect(digest.futureItems, isEmpty);

      expect(await builder.toggleTask(digest.tasks.single), isTrue);
      expect((await builder.build()).openTaskCount, 1);
    });

    test('says so when the CR has taken it down', () async {
      await post('p1', due: 3);
      final task = (await builder.build()).tasks.single;
      await db.delete('class_posts');
      expect(await builder.toggleTask(task), isFalse);
    });

    test('a quiz is called a quiz', () async {
      await post('p1', kind: 'quiz', title: 'Quiz 2', due: 3);
      final digest = await builder.build();
      expect(digest.tasks.single.label, 'Quiz');
      expect(digest.futureItems.single.label, 'Quiz');
      expect(digest.quizzesLine, '1 this week');
    });

    test('a quiz with no date yet is still on the Quizzes list', () async {
      await post('p1', kind: 'quiz', title: 'Quiz 2');
      final digest = await builder.build();
      expect(digest.futureItems.single.kind, UpcomingKind.quiz);
      expect(digest.quizzesLine, '1 with no date');
    });
  });

  group('the same assignment, said more than once', () {
    test('is one line, and one tick reaches everywhere', () async {
      await lecture(
        'mon',
        '## Assignments\n- [ ] Assignment 3 — normalise the orders — due ${iso(4)}',
        day: -3,
      );
      await lecture(
        'wed',
        '## Assignments\n- [ ] Assignment 3 — on the LMS — due ${iso(4)}',
        day: -1,
      );
      await post('p1', due: 4, body: 'Groups of two.');

      var digest = await builder.build();
      expect(digest.tasks, hasLength(1));
      expect(digest.futureItems, hasLength(1));
      final task = digest.tasks.single;
      expect(task.postedBy, 'Sana Tariq');
      // Nothing anybody said about it is lost, and there is a lecture to open.
      expect(task.details, contains('Groups of two.'));
      expect(task.details, contains('normalise the orders'));
      expect(task.details, contains('on the LMS'));
      expect(task.recordingId, isNotEmpty);

      expect(await builder.toggleTask(task), isTrue);
      expect(await notesOf('mon'), contains('- [x] Assignment 3'));
      expect(await notesOf('wed'), contains('- [x] Assignment 3'));
      expect((await db.query('class_posts')).single['done_at'], isNotNull);

      digest = await builder.build();
      expect(digest.openTaskCount, 0);
      expect(await builder.toggleTask(digest.tasks.single), isTrue);
      expect(await notesOf('mon'), contains('- [ ] Assignment 3'));
      expect((await db.query('class_posts')).single['done_at'], isNull);
    });

    test('a date given later is the date', () async {
      await lecture('a', '## Assignments\n- [ ] Assignment 3', day: -5);
      await lecture(
        'b',
        '## Assignments\n- [ ] Assignment 3 — due ${iso(4)}',
        day: -1,
      );
      final digest = await builder.build();
      expect(digest.tasks.single.dueAt, isNotNull);
    });

    test('two dates are two things to hand in', () async {
      await lecture(
        'a',
        '## Assignments\n- [ ] Assignment — due ${iso(2)}',
        day: -7,
      );
      await lecture('b', '## Assignments\n- [ ] Assignment — due ${iso(9)}');
      expect((await builder.build()).tasks, hasLength(2));
    });

    test('a name every week has is not one thing', () async {
      await lecture('a', '## Tasks\n- [ ] Go over the notes', day: -7);
      await lecture('b', '## Tasks\n- [ ] Go over the notes');
      final digest = await builder.build();
      expect(digest.tasks, hasLength(2));
      await builder.toggleTask(digest.tasks.first);
      expect((await builder.build()).openTaskCount, 1);
    });

    test('another course has its own Assignment 3', () async {
      await db.insert('subjects', {
        'id': 'la',
        'name': 'Linear Algebra',
        'color': '#22aa55',
        'created_at': '2026-01-01',
        'updated_at': '2026-01-01',
      });
      await lecture('a', '## Assignments\n- [ ] Assignment 3 — due ${iso(2)}');
      await lecture(
        'b',
        '## Assignments\n- [ ] Assignment 3 — due ${iso(2)}',
        subject: 'la',
      );
      expect((await builder.build()).tasks, hasLength(2));
    });

    test('a quiz first heard of without a date is not listed twice', () async {
      await lecture(
        'a',
        '## Quizzes & Exams\n- Quiz 2 — date to be told',
        day: -5,
      );
      await lecture('b', '## Quizzes & Exams\n- Quiz 2 — ${iso(3)}', day: -1);
      final digest = await builder.build();
      expect(digest.futureItems, hasLength(1));
      expect(digest.futureItems.single.daysAway, 3);
    });
  });

  group('last term', () {
    test('is on the Tasks list and not in the count', () async {
      await lecture(
        'old',
        '## Assignments\n- [ ] Assignment 1 — due ${iso(-40)}\n'
            '## Tasks\n- [ ] Read the handout',
        day: -45,
      );
      await lecture('new', '## Tasks\n- [ ] Read chapter 9', day: -1);

      final digest = await builder.build();
      expect(digest.tasks, hasLength(3));
      expect(digest.openTaskCount, 1);
      expect(digest.todayTasks.single.text, 'Read chapter 9');
      expect(digest.oldTasks, hasLength(2));
    });

    test('a week late is late, not old', () async {
      await lecture(
        'a',
        '## Assignments\n- [ ] Assignment 1 — due ${iso(-7)}',
        day: -10,
      );
      expect((await builder.build()).openTaskCount, 1);
    });

    test('"a quiz soon", said two months ago, is not coming up', () async {
      await lecture('a', '## Quizzes & Exams\n- Surprise quiz soon', day: -60);
      final digest = await builder.build();
      expect(digest.futureItems, isEmpty);
      expect(digest.quizzesLine, 'None coming up');
    });
  });

  group('news from the CR', () {
    test('is kept, newest first, and rings the bell once', () async {
      await post('n1', kind: 'cancelled', title: 'No class on Monday', due: 2);
      await post('n2', kind: 'slides', title: 'Slides, week 4', day: -20);
      await post('n3', kind: 'notice', title: 'Long gone', day: -50);

      var digest = await builder.build();
      expect(digest.notices.map((p) => p.id), ['n1', 'n2']);
      expect(digest.news.map((p) => p.id), ['n1']);
      expect(digest.notices.every((p) => !p.seen), isTrue);
      // A cancelled class is not something to do.
      expect(digest.tasks, isEmpty);
      expect(digest.futureItems.single.label, 'Class cancelled');

      await const ClassPostsDao().markAllSeen();
      digest = await builder.build();
      expect(digest.notices.every((p) => p.seen), isTrue);
    });

    test('a class cancelled yesterday is not news today', () async {
      await post('n1', kind: 'cancelled', due: -1, day: -2);
      expect((await builder.build()).news, isEmpty);
    });
  });

  test('a streak is lectures you recorded, not ones you were sent', () async {
    await lecture('mine', '## Summary\nx');
    await lecture('sent', '## Summary\nx', day: -1, fromNote: 'n1');
    expect((await builder.build()).streakDays, 1);
  });

  test('two boxes of one lecture ticked at once are both ticked', () async {
    await lecture('a', '## Tasks\n- [ ] One thing\n- [ ] Another thing');
    final tasks = (await builder.build()).tasks;
    await Future.wait(tasks.map(builder.toggleTask));
    final notes = await notesOf('a');
    expect(notes, contains('- [x] One thing'));
    expect(notes, contains('- [x] Another thing'));
  });

  test('a phone that cannot be read keeps showing what it had', () async {
    await lecture('a', '## Tasks\n- [ ] Read chapter 9');
    final before = await builder.build();
    await db.close();
    expect((await builder.build()).tasks, hasLength(before.tasks.length));
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
  });

  test('days are counted on the calendar, not in hours', () {
    // The night the clocks go forward is 23 hours long.
    expect(
      daysBetween(DateTime(2026, 3, 28, 23, 50), DateTime(2026, 3, 29, 0, 5)),
      1,
    );
    expect(daysBetween(DateTime(2026, 3, 29), DateTime(2026, 3, 30)), 1);
    expect(daysBetween(DateTime(2026, 3, 1), DateTime(2026, 2, 28)), -1);
  });

  group('on the screen', () {
    Future<void> show(WidgetTester tester, Widget screen) async {
      await tester.binding.setSurfaceSize(const Size(390, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MultiRepositoryProvider(
          providers: [
            RepositoryProvider<RecordingDao>(create: (_) => dao),
            RepositoryProvider<RecordingFeed>(create: (_) => RecordingFeed()),
            RepositoryProvider<SubjectDao>(create: (_) => SubjectDao()),
            RepositoryProvider<TimetableDao>(create: (_) => TimetableDao()),
          ],
          child: MaterialApp(home: screen),
        ),
      );
      await settle(tester);
    }

    testWidgets('Home shows the news, and the bell empties', (tester) async {
      await tester.runAsync(() async {
        await post('n1', kind: 'cancelled', title: 'No class on Monday');
        await post('p1', due: 1, title: 'Assignment 4');
      });
      await show(tester, const HomeScreen());

      expect(find.text('From your class'), findsOneWidget);
      expect(find.text('No class on Monday'), findsOneWidget);
      expect(find.textContaining('Class cancelled'), findsWidgets);
      expect(find.bySemanticsLabel('1 things need you'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('1 things need you'));
      await settle(tester);
      expect(find.text('Needs you'), findsOneWidget);
      expect(find.text('FROM YOUR CLASS  ·  1'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      expect(find.bySemanticsLabel('Nothing needs attention'), findsOneWidget);
    });

    testWidgets('ticking the CR\'s assignment on Home sticks', (tester) async {
      await tester.runAsync(() => post('p1', due: 1, title: 'Assignment 4'));
      await show(tester, const HomeScreen());
      expect(find.text('1 to do'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Mark as done'));
      await settle(tester);
      expect(find.text('All clear'), findsOneWidget);
      expect(find.textContaining('Couldn\'t update'), findsNothing);
    });

    testWidgets('a list refreshes itself when the class arrives', (
      tester,
    ) async {
      await show(tester, const TasksScreen());
      expect(find.text('No tasks yet'), findsOneWidget);
      await tester.runAsync(() async {
        await post('p1', due: 1, title: 'Assignment 4');
        await post('p2', kind: 'notice', title: 'x');
        // Anything that writes says so; this is the shortest one that does.
        await const ClassPostsDao().markAllSeen();
      });
      await settle(tester);
      expect(find.text('Assignment 4'), findsOneWidget);
    });

    testWidgets('old work is on the Tasks list, at the end', (tester) async {
      await tester.runAsync(() async {
        await lecture(
          'old',
          '## Assignments\n- [ ] Assignment 1 — due ${iso(-40)}',
          day: -45,
        );
        await post('p1', due: 1, title: 'Assignment 4');
      });
      await show(tester, const TasksScreen());
      expect(find.text('A WHILE AGO'), findsOneWidget);
      expect(find.text('Assignment 1'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Assignment 4')).dy,
        lessThan(tester.getTopLeft(find.text('Assignment 1')).dy),
      );
    });

    testWidgets('Quizzes and Calendar draw everything they can be given', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await post('q1', kind: 'quiz', title: 'Quiz 2', due: 3);
        await post('q2', kind: 'quiz', title: 'Surprise');
        await post('q3', kind: 'quiz', title: 'Final exam', due: 40);
        await post('n1', kind: 'cancelled', title: 'No class', due: 1);
      });
      await show(tester, const QuizzesScreen());
      expect(find.text('Quiz 2'), findsOneWidget);
      expect(find.text('Final exam'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await show(tester, const CalendarScreen());
      expect(find.text('CLASS CANCELLED'), findsOneWidget);
      expect(find.text('No class'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('nothing spills over at the largest font size', (tester) async {
      await tester.runAsync(() async {
        await post(
          'p1',
          due: 1,
          title: 'Assignment 4, the one about normalising the orders table',
          body: 'Submit at https://example.com/a/very/long/address/indeed.',
        );
        await post(
          'n1',
          kind: 'cancelled',
          title: 'Tomorrow is off because the hall is being used for exams',
        );
      });
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(tester, const HomeScreen());
      expect(tester.takeException(), isNull);
      await show(tester, const TasksScreen());
      expect(tester.takeException(), isNull);
    });
  });
}

/// Let the database answer and the screen draw it.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 250));
  }
}
