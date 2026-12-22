import 'package:flutter/foundation.dart';

import '../../../core/services/notes_parser.dart';
import '../../../core/utils/calendar_days.dart';
import '../../recording/data/local/recording_dao.dart';
import '../../class_space/data/class_posts_dao.dart';
import '../../recording/data/local/recording_database.dart';
import '../../recording/data/local/recording_feed.dart';
import '../../subjects/data/subject_dao.dart';

/// What kind of thing is coming up.
///
/// Worked out from the wording of a deadline, since the notes do not label
/// them. "Quiz on chapter 4" is a quiz; "Lab report 3" is an assignment.
enum UpcomingKind {
  quiz('Quiz'),
  assignment('Assignment'),
  other('Due');

  const UpcomingKind(this.label);
  final String label;

  /// Words that mean a quiz on their own.
  static const _quizWords = ['quiz', 'exam', 'test', 'midterm', 'viva'];

  /// Words that suggest a quiz but often sit next to an assignment word —
  /// "final project" is a project, "final exam" is an exam.
  static const _weakQuizWords = ['final', 'finals', 'paper'];

  static const _assignmentWords = [
    'assignment',
    'report',
    'problem set',
    'essay',
    'submission',
    'homework',
    'project',
    'presentation',
    'lab',
  ];

  /// Whole-word match, so "syllabus" is not a lab and "latest" is not a test.
  static bool _mentions(String text, List<String> words) => words.any(
    (word) =>
        RegExp('(?<![a-z])${RegExp.escape(word)}(?![a-z])').hasMatch(text),
  );

  static UpcomingKind from(String description) {
    final text = description.toLowerCase();
    if (_mentions(text, _quizWords)) return UpcomingKind.quiz;
    if (_mentions(text, _assignmentWords)) return UpcomingKind.assignment;
    if (_mentions(text, _weakQuizWords)) return UpcomingKind.quiz;
    return UpcomingKind.other;
  }
}

/// One piece of work from a lecture: a graded assignment or an ungraded task.
class HomeTask {
  final String text;
  final bool done;
  final String recordingId;
  final String recordingTitle;
  final String? subjectName;

  /// The subject's colour, as stored: "#5244e3".
  final String? subjectColor;

  /// When it is due, when that was said. Tasks in older notes carry no date of
  /// their own, and borrow the nearest one from the same lecture.
  final DateTime? dueAt;

  /// Graded work the lecturer set, as opposed to reading or practice.
  final bool isAssignment;

  /// A quiz the class was told about. It sits on the list until it has been
  /// sat.
  final bool isQuiz;

  /// How to submit it, marks, format — whatever the lecture said.
  final String? details;

  /// Where the checklist line sits in the lecture's notes, so it can be ticked
  /// from outside the notes screen.
  final int? lineIndex;

  /// Set when this came from a class representative rather than out of a
  /// lecture's notes. Holds the announcement's id, so ticking it off writes
  /// to the right row — and the row is this phone's own, because one student
  /// finishing an assignment must not tick it off for the other thirty-nine.
  final String? postId;

  /// Who announced it. Shown because a deadline is worth more when it is
  /// attributed: "Sana posted this" is checkable, and an anonymous one is not.
  final String? postedBy;

  /// The day it was first heard of: when the lecture was, or when the class
  /// was told. All there is to go by when it was given no date.
  final DateTime? notedAt;

  final String? subjectId;

  /// Every place this same piece of work is written down, when there is more
  /// than one: three lectures that all said "Assignment 3 is due Monday", or a
  /// lecture and the CR. Ticking it ticks it in all of them.
  final List<HomeTask> places;

  const HomeTask({
    required this.text,
    required this.done,
    required this.recordingId,
    required this.recordingTitle,
    this.subjectId,
    this.subjectName,
    this.subjectColor,
    this.dueAt,
    this.lineIndex,
    this.isAssignment = false,
    this.isQuiz = false,
    this.details,
    this.postId,
    this.postedBy,
    this.notedAt,
    this.places = const [],
  });

  /// Announced by a CR, rather than found in a lecture.
  bool get fromClass => postId != null;

  /// What to call it.
  String get label => isAssignment
      ? 'Assignment'
      : isQuiz
      ? 'Quiz'
      : 'Task';

  /// Too long ago for anybody to still be on it: two weeks past its date, or a
  /// month since it was mentioned with no date at all.
  ///
  /// Nobody goes back and ticks off last term. Counted for ever, it is "41
  /// things to do" on the first day of a new one, and the three that matter
  /// are somewhere underneath. It stays on the Tasks list, at the end.
  bool isOld({DateTime? now}) {
    final due = dueAt;
    if (due != null) return daysFromToday(due, now: now) < -14;
    final noted = notedAt;
    return noted != null && daysFromToday(noted, now: now) < -30;
  }

  /// The same piece of work, written down in several [places].
  ///
  /// What the CR said comes first, then a mention that gives a date, then the
  /// newest. Whatever else was said about it is kept underneath.
  factory HomeTask.together(List<HomeTask> places) {
    final ranked = [
      ...places.where((t) => t.fromClass),
      ...places.where((t) => !t.fromClass && t.dueAt != null),
      ...places.where((t) => !t.fromClass && t.dueAt == null),
    ];
    final lead = ranked.first;
    final lecture = ranked.where((t) => t.recordingId.isNotEmpty).firstOrNull;
    final said = <String>{
      for (final t in ranked)
        if ((t.details ?? '').trim().isNotEmpty) t.details!.trim(),
    };
    DateTime? latest;
    for (final noted in ranked.map((t) => t.notedAt).nonNulls) {
      if (latest == null || noted.isAfter(latest)) latest = noted;
    }
    return HomeTask(
      text: lead.text,
      done: places.any((t) => t.done),
      recordingId: lecture?.recordingId ?? '',
      recordingTitle: lecture?.recordingTitle ?? lead.recordingTitle,
      subjectId: lead.subjectId,
      subjectName: lead.subjectName,
      subjectColor: lead.subjectColor,
      dueAt: ranked.map((t) => t.dueAt).nonNulls.firstOrNull,
      lineIndex: lead.lineIndex,
      isAssignment: places.any((t) => t.isAssignment),
      isQuiz: places.any((t) => t.isQuiz),
      details: said.isEmpty ? null : said.join('\n\n'),
      postId: lead.postId,
      postedBy: lead.postedBy,
      notedAt: latest,
      places: places,
    );
  }
}

/// A dated commitment pulled out of a lecture's notes.
class UpcomingItem {
  final String title;
  final DateTime? date;
  final String rawDate;
  final UpcomingKind kind;
  final String recordingId;
  final String recordingTitle;
  final String? subjectId;
  final String? subjectName;

  /// The subject's colour, as stored: "#5244e3".
  final String? subjectColor;

  /// What it covers, its format, how to submit — whatever the lecture said.
  final String? details;

  /// Set when a class representative announced this rather than a lecture
  /// mentioning it. There is no lecture to open in that case.
  final String? postId;

  /// Who announced it.
  final String? postedBy;

  /// What the CR called it, when that is not one of the [kind]s: "Class
  /// cancelled" is not something that is due.
  final String? called;

  /// The day of the lecture that mentioned it, or of the announcement.
  final DateTime? notedAt;

  const UpcomingItem({
    required this.title,
    required this.rawDate,
    required this.kind,
    required this.recordingId,
    required this.recordingTitle,
    this.date,
    this.subjectId,
    this.subjectName,
    this.subjectColor,
    this.details,
    this.postId,
    this.postedBy,
    this.called,
    this.notedAt,
  });

  /// Announced by a CR, rather than found in a lecture.
  bool get fromClass => postId != null;

  String get label => called ?? kind.label;

  /// Whole days from today. Negative once it has passed.
  int? get daysAway => switch (date) {
    final due? => daysFromToday(due),
    null => null,
  };

  /// Still to come. "There will be a quiz soon", said two months ago with no
  /// date, has happened or was never going to.
  bool get isAhead {
    final days = daysAway;
    if (days != null) return days >= 0;
    final noted = notedAt;
    return noted == null || daysFromToday(noted) >= -30;
  }
}

/// Everything the dashboard shows, gathered in one pass.
class HomeDigest {
  final List<HomeTask> tasks;
  final List<UpcomingItem> upcoming;
  final int subjectCount;
  final int recordingCount;
  final int awaitingCount;
  final int streakDays;

  /// What the CRs said that is news rather than work: a class cancelled,
  /// slides put up, a notice. The last thirty days of it, newest first.
  final List<ClassPost> notices;

  const HomeDigest({
    this.tasks = const [],
    this.upcoming = const [],
    this.notices = const [],
    this.subjectCount = 0,
    this.recordingCount = 0,
    this.awaitingCount = 0,
    this.streakDays = 0,
  });

  int get openTaskCount =>
      tasks.where((task) => !task.done && !task.isOld()).length;

  /// Work still to be done, soonest first, with undated ones last.
  List<HomeTask> get openTasks =>
      _soonestFirst(tasks.where((task) => !task.done && !task.isOld()));

  /// Never ticked off, and too old to still be waiting for anybody.
  List<HomeTask> get oldTasks =>
      _soonestFirst(tasks.where((task) => !task.done && task.isOld()));

  /// Open tasks, soonest first, with undated ones last.
  List<HomeTask> get todayTasks {
    // A couple of finished ones give the list a sense of progress.
    final done = tasks.where((task) => task.done && !task.isOld()).take(2);
    return [...openTasks, ...done];
  }

  static List<HomeTask> _soonestFirst(Iterable<HomeTask> tasks) {
    // Numbered first: sorting may otherwise shuffle the ones that are equal,
    // and a list that changes order by itself looks like it lost something.
    final numbered = tasks.indexed.toList()
      ..sort((x, y) {
        final (a, b) = (x.$2.dueAt, y.$2.dueAt);
        if (a != null && b != null) {
          final byDate = a.compareTo(b);
          if (byDate != 0) return byDate;
        } else if (a != null || b != null) {
          return a == null ? 1 : -1;
        }
        return x.$1.compareTo(y.$1);
      });
    return [for (final (_, task) in numbered) task];
  }

  /// Still to come, soonest first.
  List<UpcomingItem> get futureItems =>
      upcoming.where((i) => i.isAhead).toList()..sort((a, b) {
        final byDate = (a.daysAway ?? 99999).compareTo(b.daysAway ?? 99999);
        return byDate != 0 ? byDate : a.title.compareTo(b.title);
      });

  /// What Home says about the class: this week's, and not a class cancelled
  /// on a day that has been.
  List<ClassPost> get news => [
    for (final post in notices)
      if (daysFromToday(post.createdAt) >= -7 &&
          (post.dueAt == null || daysFromToday(post.dueAt!) >= 0))
        post,
  ];

  /// "2 this week", "Next in 12 days" — for the card on Home.
  ///
  /// It said "None coming up" with a midterm three weeks away listed under
  /// "Coming up" further down the same screen.
  String get quizzesLine {
    if (quizzesThisWeek > 0) return '$quizzesThisWeek this week';
    final ahead = futureItems.where((i) => i.kind == UpcomingKind.quiz);
    if (ahead.isEmpty) return 'None coming up';
    final days = ahead.first.daysAway;
    return days != null ? 'Next in $days days' : '${ahead.length} with no date';
  }

  int get quizzesThisWeek => upcoming.where((item) {
    final days = item.daysAway;
    return item.kind == UpcomingKind.quiz &&
        days != null &&
        days >= 0 &&
        days <= 7;
  }).length;
}

/// Builds the dashboard's data out of the notes already on the device.
///
/// Tasks and deadlines are not stored as rows — they live inside the markdown
/// each AI reply produced — so they are parsed back out on demand.
class HomeDigestBuilder {
  final RecordingDao _dao;
  final RecordingFeed _feed;
  final SubjectDao _subjects;

  const HomeDigestBuilder({
    required RecordingDao dao,
    required RecordingFeed feed,
    required SubjectDao subjects,
  }) : _dao = dao,
       _feed = feed,
       _subjects = subjects;

  /// The most recent digest, so a screen coming back into view can show it
  /// at once and refresh quietly rather than flash a loading state.
  static HomeDigest? last;

  /// Notes already read, keyed by lecture.
  ///
  /// Every build of this digest parsed every lecture's notes again, including
  /// the hundred that had not changed since the last build. By the end of a
  /// term that is half a megabyte of markdown re-read on the UI thread each
  /// time Home comes into view, for an answer that was already known.
  ///
  /// The markdown's own hash is the version: if a lecture's notes change at
  /// all, it is parsed again, and if they do not, it never is.
  static final Map<String, ({int hash, ParsedNotes notes})> _readAlready = {};

  /// Forget everything parsed. For tests, and for after a bulk delete.
  @visibleForTesting
  static void forgetParsed() => _readAlready.clear();

  /// Parse a lecture's notes, or hand back the last time they were parsed.
  static ParsedNotes _parse(String id, String markdown) {
    final hash = markdown.hashCode;
    final already = _readAlready[id];
    if (already != null && already.hash == hash) return already.notes;
    final fresh = NotesParser.parse(markdown);
    _readAlready[id] = (hash: hash, notes: fresh);
    return fresh;
  }

  Future<HomeDigest> build() async {
    try {
      final subjects = await _subjects.listSubjects();
      final recordings = await _feed.list();
      final awaiting = await _feed.awaitingCount();
      final posts = await const ClassPostsDao().all();

      final tasks = <HomeTask>[];
      final dated = <UpcomingItem>[];

      // What the CRs announced. These are not part of any lecture — a CR
      // posts an assignment on Tuesday for a course that last met Monday —
      // so they come from their own table and join the same two lists. First,
      // because where a lecture said the same thing the CR's word is the one
      // to show.
      for (final post in posts) {
        _guarded(post.id, () => _readPost(post, tasks, dated));
      }
      for (final recording in recordings) {
        _guarded(
          recording['id'] as String,
          () => _readLecture(recording, tasks, dated),
        );
      }

      // A lecture that has been deleted should not keep its notes in memory
      // for the rest of the session.
      final live = {for (final r in recordings) r['id'] as String};
      _readAlready.removeWhere((id, _) => !live.contains(id));

      final work = together(tasks);
      return last = HomeDigest(
        tasks: work,
        upcoming: comingUp(work: work, dated: dated),
        notices: [
          for (final post in posts)
            if (!post.isWork &&
                (daysFromToday(post.createdAt) >= -30 ||
                    (post.dueAt != null && daysFromToday(post.dueAt!) >= 0)))
              post,
        ],
        // Unsorted is a holding folder, not a course.
        subjectCount: subjects
            // A lab is part of its course, not another course.
            .where(
              (s) =>
                  s['id'] != RecordingDatabase.unsortedSubjectId &&
                  s['isLab'] != true,
            )
            .length,
        recordingCount: recordings.length,
        awaitingCount: awaiting,
        streakDays: _streak(recordings),
      );
    } catch (e) {
      debugPrint('HomeDigest: could not build: $e');
      // What was there a moment ago. An empty Home says every lecture is
      // gone, which is a worse thing to be told than nothing.
      return last ?? const HomeDigest();
    }
  }

  /// One lecture that cannot be read costs that lecture, not the whole list.
  static void _guarded(String id, void Function() read) {
    try {
      read();
    } catch (e) {
      debugPrint('HomeDigest: could not read $id: $e');
    }
  }

  static void _readPost(
    ClassPost post,
    List<HomeTask> tasks,
    List<UpcomingItem> dated,
  ) {
    if (post.isWork) {
      tasks.add(
        HomeTask(
          text: post.title,
          done: post.done,
          // No lecture to open; the task opens the announcement instead.
          recordingId: '',
          recordingTitle: post.subjectName ?? 'Your class',
          subjectId: post.subjectId,
          subjectName: post.subjectName,
          subjectColor: post.subjectColor,
          dueAt: post.dueAt,
          isAssignment: post.kind == 'assignment',
          isQuiz: post.kind == 'quiz',
          details: post.body,
          postId: post.id,
          postedBy: post.author,
          notedAt: post.createdAt,
        ),
      );
    }
    // Assignments get here by being work. A quiz is worth knowing about even
    // before it has a date.
    if (post.kind == 'assignment' || post.done) return;
    if (post.dueAt == null && post.kind != 'quiz') return;
    dated.add(
      UpcomingItem(
        title: post.title,
        date: post.dueAt,
        rawDate: '',
        kind: post.kind == 'quiz' ? UpcomingKind.quiz : UpcomingKind.other,
        called: post.label,
        recordingId: '',
        recordingTitle: post.subjectName ?? 'Your class',
        subjectId: post.subjectId,
        subjectName: post.subjectName,
        subjectColor: post.subjectColor,
        details: post.body,
        postId: post.id,
        postedBy: post.author,
        notedAt: post.createdAt,
      ),
    );
  }

  static void _readLecture(
    Map<String, dynamic> recording,
    List<HomeTask> tasks,
    List<UpcomingItem> dated,
  ) {
    final id = recording['id'] as String;
    // The feed already read the notes; no second query per lecture.
    final markdown = recording['notesMarkdown'] as String?;
    if (markdown == null || markdown.isEmpty) return;

    final parsed = _parse(id, markdown);
    final title = recording['title'] as String? ?? 'Recording';
    final subject = recording['subject'] as Map<String, dynamic>?;
    final subjectId = subject?['id'] as String?;
    final subjectName = subject?['name'] as String?;
    final subjectColor = subject?['color'] as String?;
    final notedAt = DateTime.tryParse(recording['createdAt'] as String? ?? '');

    // Older notes (before assignments had their own section and dates)
    // lean on the lecture's nearest deadline for their tasks' urgency.
    // Newer notes date the assignments themselves, so tasks stay undated.
    final legacy = parsed.assignments.isEmpty && parsed.quizzes.isEmpty;
    final nearest = legacy ? _nearestDate(parsed.deadlines) : null;

    for (final (item, isAssignment) in [
      for (final assignment in parsed.assignments) (assignment, true),
      for (final task in parsed.tasks) (task, false),
    ]) {
      tasks.add(
        HomeTask(
          text: item.text,
          done: item.done,
          recordingId: id,
          recordingTitle: title,
          subjectId: subjectId,
          subjectName: subjectName,
          subjectColor: subjectColor,
          dueAt: item.due ?? (isAssignment ? null : nearest),
          lineIndex: item.lineIndex,
          isAssignment: isAssignment,
          details: item.details,
          notedAt: notedAt,
        ),
      );
    }

    void mention(
      String what,
      DateTime? date,
      String rawDate,
      UpcomingKind kind, [
      String? details,
    ]) => dated.add(
      UpcomingItem(
        title: what,
        date: date,
        rawDate: rawDate,
        kind: kind,
        recordingId: id,
        recordingTitle: title,
        subjectId: subjectId,
        subjectName: subjectName,
        subjectColor: subjectColor,
        details: details,
        notedAt: notedAt,
      ),
    );

    for (final quiz in parsed.quizzes) {
      mention(
        quiz.title,
        quiz.date,
        quiz.rawDate,
        UpcomingKind.quiz,
        quiz.details,
      );
    }
    for (final deadline in parsed.deadlines) {
      mention(
        deadline.description,
        deadline.date,
        deadline.rawDate,
        UpcomingKind.from(deadline.description),
      );
    }
  }

  /// One entry for each piece of work, however many times it was mentioned.
  ///
  /// A teacher says "Assignment 3 is due Monday" in every lecture until then,
  /// and the CR posts it as well. That is one assignment, and four lines on
  /// the list are three too many.
  @visibleForTesting
  static List<HomeTask> together(List<HomeTask> tasks) {
    final found = <List<HomeTask>>[];
    final named = <(String, String), List<List<HomeTask>>>{};
    for (final task in tasks) {
      final groups = named.putIfAbsent(
        _named(task.subjectId ?? task.subjectName, task.text),
        () => [],
      );
      final group = groups
          .where(
            (g) => g.every((t) => _sameThing(task.text, t.dueAt, task.dueAt)),
          )
          .firstOrNull;
      if (group != null) {
        group.add(task);
      } else {
        final alone = [task];
        groups.add(alone);
        found.add(alone);
      }
    }
    return [
      for (final group in found)
        group.length == 1 ? group.first : HomeTask.together(group),
    ];
  }

  /// Everything with a date to look forward to, each of it once.
  ///
  /// [work] that is finished is not coming up, and neither is a deadline some
  /// lecture gave for it.
  @visibleForTesting
  static List<UpcomingItem> comingUp({
    required List<HomeTask> work,
    required List<UpcomingItem> dated,
  }) {
    final finished = {
      for (final task in work)
        if (task.done)
          _named(task.subjectId ?? task.subjectName, task.text): task.dueAt,
    };
    final all = [
      for (final task in work)
        if (task.isAssignment && !task.done && task.dueAt != null)
          UpcomingItem(
            title: task.text,
            date: task.dueAt,
            rawDate: '',
            kind: UpcomingKind.assignment,
            recordingId: task.recordingId,
            recordingTitle: task.recordingTitle,
            subjectId: task.subjectId,
            subjectName: task.subjectName,
            subjectColor: task.subjectColor,
            details: task.details,
            postId: task.postId,
            postedBy: task.postedBy,
            notedAt: task.notedAt,
          ),
      for (final item in dated)
        if (!finished.containsKey(
              _named(item.subjectId ?? item.subjectName, item.title),
            ) ||
            !_sameThing(
              item.title,
              finished[_named(item.subjectId ?? item.subjectName, item.title)],
              item.date,
            ))
          item,
    ];

    final kept = <UpcomingItem>[];
    final named = <(String, String), List<int>>{};
    for (final item in all) {
      final at = named.putIfAbsent(
        _named(item.subjectId ?? item.subjectName, item.title),
        () => [],
      );
      final twin = at
          .where((i) => _sameThing(item.title, kept[i].date, item.date))
          .firstOrNull;
      if (twin == null) {
        at.add(kept.length);
        kept.add(item);
      } else if (kept[twin].date == null && item.date != null) {
        // "Quiz 2, date to be announced", and then it was.
        kept[twin] = item;
      }
    }
    return kept;
  }

  /// What it is called, in which course. Capitals and punctuation aside: one
  /// AI reply writes "Assignment #3" and the next "Assignment 3".
  static (String, String) _named(String? subject, String title) =>
      (subject ?? '', title.toLowerCase().replaceAll(_notAWord, ' ').trim());

  static final _notAWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  /// A name only one thing in a course can have: "Assignment 3", "Midterm".
  /// "Assignment" and "Practice questions" turn up every week.
  static final _oneOfAKind = RegExp(
    r'\d|\bmid[\s-]?terms?\b|\bfinals?\b',
    caseSensitive: false,
  );

  /// Whether two things with the same [title] are the same thing. On the same
  /// day they are. With a day missing, only if the name can belong to one
  /// thing. On two different days they are not, because hiding a real deadline
  /// is worse than showing one twice.
  static bool _sameThing(String title, DateTime? a, DateTime? b) =>
      a != null && b != null
      ? daysBetween(a, b) == 0
      : _oneOfAKind.hasMatch(title);

  /// Tick or untick [task] wherever it is written down. Returns whether it
  /// changed.
  ///
  /// The notes may have been re-pasted since the task was read, so a line is
  /// only rewritten if it is still the same task.
  Future<bool> toggleTask(HomeTask task) async {
    final done = !task.done;
    var changed = false;
    for (final one in task.places.isEmpty ? [task] : task.places) {
      if (one.done == done) continue;
      final post = one.postId;
      if (post != null) {
        changed |= await const ClassPostsDao().setDone(post, done);
        continue;
      }
      final lineIndex = one.lineIndex;
      if (lineIndex == null) continue;
      changed |= await _dao.rewriteNotes(
        one.recordingId,
        (notes) => NotesParser.toggleTask(
          notes,
          NoteTask(text: one.text, done: one.done, lineIndex: lineIndex),
        ),
      );
    }
    return changed;
  }

  static DateTime? _nearestDate(List<NoteDeadline> deadlines) {
    final dates =
        deadlines
            .map((deadline) => deadline.date)
            .whereType<DateTime>()
            .toList()
          ..sort();
    return dates.isEmpty ? null : dates.first;
  }

  /// Consecutive days up to today on which something was recorded.
  ///
  /// Today having no recording yet does not break a streak — it only ends
  /// once a whole day passes with nothing.
  static int _streak(List<Map<String, dynamic>> recordings) {
    final daysAgo = {
      for (final recording in recordings)
        // A lecture a classmate sent is not one this phone recorded.
        if (recording['fromClass'] != true)
          if (DateTime.tryParse(recording['createdAt'] as String? ?? '')
              case final created?)
            -daysFromToday(created),
    };
    var day = daysAgo.contains(0) ? 0 : 1;
    var streak = 0;
    while (daysAgo.contains(day++)) {
      streak++;
    }
    return streak;
  }
}
