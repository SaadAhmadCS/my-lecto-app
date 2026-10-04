import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../recording/data/local/recording_database.dart';
import 'class_models.dart';
import 'class_server.dart';

/// What one run of the populator changed, so the app can say so.
class Populated {
  const Populated({
    this.subjects = 0,
    this.lectures = 0,
    this.posts = 0,
    this.names = const [],
  });

  final int subjects;
  final int lectures;
  final int posts;

  /// Who to thank, for the notification. The point of showing a name is that
  /// doing the work for the class is otherwise invisible.
  final List<String> names;

  bool get anything => subjects > 0 || lectures > 0 || posts > 0;
}

/// Fills this phone in from the class.
///
/// The heart of the whole arrangement. A student joins, a CR approves them,
/// and from then on they do nothing at all: their subjects appear, their
/// timetable fills in, reminders start firing before each lecture, and every
/// lecture a recorder publishes turns up with its tasks and quizzes already
/// in their lists.
///
/// Everything lands in the tables the app already draws from, which is why
/// there are no new screens. A shared lecture is a lecture. A CR's assignment
/// is a task. The class is plumbing, not a place to visit.
class ClassPopulator {
  const ClassPopulator();

  static const _sinceKey = 'classFeedSince';

  /// Lectures per request. Forty of them with their notes is a few hundred
  /// kilobytes, which a phone on a bad connection can still finish.
  static const _pageSize = 40;

  /// How many pages one run will fetch. A whole term is caught up over two or
  /// three launches rather than holding the first one open for a minute.
  static const _maxPages = 5;
  static const _uuid = Uuid();

  /// A run already in progress, if there is one.
  ///
  /// This is started from two places — once the app is on screen, and again
  /// when somebody comes back from joining a class — and the two can overlap.
  /// Both would delete this subject's timetable and then insert it, and the
  /// second delete lands before the first insert: the class then appears on
  /// the timetable twice, which is what it looked like on a real phone.
  static Future<Populated>? _running;

  /// Pull everything new and write it in.
  ///
  /// One at a time: a second caller waits for the first and gets its answer.
  Future<Populated> run() => _running ??= _run().whenComplete(() {
    _running = null;
  });

  Future<Populated> _run() async {
    if (!ClassServer.isConfigured) return const Populated();
    await ClassServer.init();

    // Which subjects this phone is approved for, straight from the server:
    // an enrolment approved this morning has to take effect today.
    final enrolled = await ClassServer.fetchMine();
    // No signal. Everything the phone already has is still true, and removing
    // any of it now would empty somebody's timetable because of one bad
    // minute of reception.
    if (enrolled == null) return const Populated();

    final approved = enrolled.where((s) => s.isApproved).toList();

    final db = await RecordingDatabase.database;
    await _dropWhatIsGone(db, approved);
    if (approved.isEmpty) return const Populated();
    final subjectsAdded = await _syncSubjects(db, approved);
    await _syncTimetable(db, approved);

    final client = ClassServer.client;
    if (client == null) return Populated(subjects: subjectsAdded);

    final prefs = await SharedPreferences.getInstance();
    final since = prefs.getString(_sinceKey);

    var lectureCount = 0;
    var postCount = 0;
    final names = <String>{};
    var from = since;

    try {
      // A page at a time. A student joining mid-term has a whole term of
      // lectures waiting, and asking for all of it at once is a two-megabyte
      // reply to a phone on one bar. Each page is written and remembered
      // before the next is asked for, so a lost connection costs that page
      // and nothing before it.
      for (var page = 0; page < _maxPages; page++) {
        final feed = await client.rpc(
          'my_feed',
          params: {'p_since': from, 'p_limit': _pageSize},
        );
        final map = (feed as Map).cast<String, dynamic>();

        final lectures = await _takeLectures(
          db,
          (map['lectures'] as List? ?? const []),
        );
        final posts = await _takePosts(db, (map['posts'] as List? ?? const []));
        lectureCount += lectures.count;
        postCount += posts.count;
        names.addAll({...lectures.names, ...posts.names});

        // Remembered as the newest row actually received, not as "now":
        // anything written while this page was in flight is then still ahead
        // of the mark and arrives next time, rather than being skipped.
        final through = (map['through'] ?? map['now']) as String?;
        if (through == null) break;
        await prefs.setString(_sinceKey, through);
        from = through;

        if (map['more'] != true) break;
      }

      return Populated(
        subjects: subjectsAdded,
        lectures: lectureCount,
        posts: postCount,
        names: names.toList(),
      );
    } catch (e) {
      // Whatever already landed is kept, and the mark is already past it.
      debugPrint('ClassPopulator: could not read the feed ($e)');
      return Populated(
        subjects: subjectsAdded,
        lectures: lectureCount,
        posts: postCount,
        names: names.toList(),
      );
    }
  }

  /// Take out anything the class no longer has.
  ///
  /// A CR deleting a subject, or taking somebody out of one, has to reach the
  /// phones — otherwise a course sits on forty timetables for the rest of the
  /// term, firing reminders for a class that is not happening, and nobody can
  /// get rid of it because the app never offered it to them in the first
  /// place.
  ///
  /// Only ever called with a list that genuinely came from the server; see
  /// [ClassServer.fetchMine].
  Future<void> _dropWhatIsGone(
    Database db,
    List<EnrolledSubject> approved,
  ) async {
    final keep = {for (final s in approved) s.subjectId};
    final linked = await db.query(
      'subjects',
      columns: ['class_subject_id'],
      where: 'class_subject_id IS NOT NULL',
    );
    for (final row in linked) {
      final id = row['class_subject_id'] as String;
      if (!keep.contains(id)) await removeSubject(id);
    }
  }

  /// Start again from the beginning on the next run.
  ///
  /// Used after leaving and rejoining: the phone has forgotten the lectures,
  /// so it has to be allowed to ask for them again.
  static Future<void> forgetWhereWeGotTo() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sinceKey);
  }

  // -------------------------------------------------------------------------
  // Subjects
  // -------------------------------------------------------------------------

  /// Make sure every class subject has a folder on this phone.
  ///
  /// Matched by name first. A student who already recorded "Advanced Database
  /// Systems" themselves should get the class's lectures in that same folder,
  /// not a second one beside it with the same name.
  Future<int> _syncSubjects(Database db, List<EnrolledSubject> approved) async {
    var added = 0;
    final now = DateTime.now().toIso8601String();

    for (final subject in approved) {
      final linked = await db.query(
        'subjects',
        columns: ['id'],
        where: 'class_subject_id = ?',
        whereArgs: [subject.subjectId],
        limit: 1,
      );
      if (linked.isNotEmpty) {
        // Already linked: keep the name and teacher in step, since a CR
        // correcting a course name should correct it everywhere.
        await db.update(
          'subjects',
          {
            'name': subject.name,
            if (subject.teacher != null) 'teacher': subject.teacher,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [linked.first['id']],
        );
        continue;
      }

      final sameName = await db.query(
        'subjects',
        columns: ['id'],
        where: 'lower(trim(name)) = ? AND class_subject_id IS NULL',
        whereArgs: [subject.name.trim().toLowerCase()],
        limit: 1,
      );

      if (sameName.isNotEmpty) {
        await db.update(
          'subjects',
          {
            'class_subject_id': subject.subjectId,
            if (subject.teacher != null) 'teacher': subject.teacher,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [sameName.first['id']],
        );
        continue;
      }

      await db.insert('subjects', {
        'id': _uuid.v4(),
        'name': subject.name,
        'color': subject.color,
        'teacher': subject.teacher,
        'class_subject_id': subject.subjectId,
        'created_at': now,
        'updated_at': now,
      });
      added++;
    }
    return added;
  }

  /// The local subject id for a class subject, if there is one.
  Future<String?> _localSubjectId(Database db, String classSubjectId) async {
    final rows = await db.query(
      'subjects',
      columns: ['id'],
      where: 'class_subject_id = ?',
      whereArgs: [classSubjectId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['id'] as String;
  }

  // -------------------------------------------------------------------------
  // The timetable
  // -------------------------------------------------------------------------

  /// Replace the class's slots, leaving the student's own alone.
  ///
  /// This is the single biggest thing a class gives somebody: they never type
  /// a timetable, and when a room changes it changes on forty phones. Only
  /// rows carrying a `class_subject_id` are touched — anything they added
  /// themselves stays, even for the same subject.
  @visibleForTesting
  Future<void> syncTimetableForTesting(List<EnrolledSubject> approved) async =>
      _syncTimetable(await RecordingDatabase.database, approved);

  Future<void> _syncTimetable(
    Database db,
    List<EnrolledSubject> approved,
  ) async {
    final now = DateTime.now().toIso8601String();

    for (final subject in approved) {
      final localId = await _localSubjectId(db, subject.subjectId);
      if (localId == null) continue;

      await db.delete(
        'timetable_slots',
        where: 'class_subject_id = ?',
        whereArgs: [subject.subjectId],
      );

      for (final slot in subject.slots) {
        // The same class, already on their timetable because they typed or
        // imported it themselves before joining. Keeping both shows the
        // lecture twice and, worse, fires two reminders for it — so the
        // student's own copy of a class the class now provides goes, and the
        // authoritative one stays. Only an exact match on the day and the
        // start: anything else is a different class they know about and we
        // do not.
        await db.delete(
          'timetable_slots',
          where:
              'subject_id = ? AND class_subject_id IS NULL '
              'AND weekday = ? AND start_minute = ?',
          whereArgs: [localId, slot.weekday, slot.startMinute],
        );

        await db.insert('timetable_slots', {
          'id': _uuid.v4(),
          'subject_id': localId,
          'class_subject_id': subject.subjectId,
          'weekday': slot.weekday,
          'start_minute': slot.startMinute,
          'end_minute': slot.endMinute,
          'room': slot.room,
          'is_lab': subject.isLab ? 1 : 0,
          'remind': 1,
          'created_at': now,
        });
      }
    }
  }

  // -------------------------------------------------------------------------
  // Lectures
  // -------------------------------------------------------------------------

  /// Write each shared lecture in as a lecture of this phone's own.
  ///
  /// Not a copy to read — a lecture. It sits in the subject's folder with the
  /// others, its notes open the same way, and the assignments and quizzes
  /// inside it are read into Tasks and Quizzes like any other lecture's.
  /// Someone who missed Monday ends up in the same position as someone who
  /// was there.
  Future<({int count, Set<String> names})> _takeLectures(
    Database db,
    List<dynamic> rows,
  ) async {
    var count = 0;
    final names = <String>{};

    for (final raw in rows) {
      final row = (raw as Map).cast<String, dynamic>();
      final postId = row['id'] as String?;
      final classSubjectId = row['subject_id'] as String?;
      final notes = row['notes'] as String?;
      if (postId == null || classSubjectId == null || notes == null) continue;

      // Their own lecture coming back to them. They already have it.
      if (row['author_is_me'] == true) continue;

      final localId = await _localSubjectId(db, classSubjectId);
      if (localId == null) continue;

      final author = (row['author'] as String?)?.trim() ?? 'a classmate';
      final date =
          DateTime.tryParse(row['lecture_date'] as String? ?? '') ??
          DateTime.now();
      final now = DateTime.now().toIso8601String();

      final existing = await db.query(
        'recordings',
        columns: ['id'],
        where: 'from_note_id = ?',
        whereArgs: [postId],
        limit: 1,
      );

      if (existing.isNotEmpty) {
        // Republished — a recorder fixing a bad paste. The notes are replaced
        // rather than a second lecture appearing for the same day.
        await db.update(
          'recordings',
          {
            'title': row['title'] as String? ?? 'Lecture',
            'notes_markdown': notes,
            'notes_updated_at': now,
            'updated_at': now,
            'from_author': author,
          },
          where: 'id = ?',
          whereArgs: [existing.first['id']],
        );
        continue;
      }

      // Not seen before as a class lecture — but this phone may have recorded
      // the very same class itself. Somebody who records a lecture and then
      // has it published by a recorder would otherwise find it twice in their
      // subject, once as theirs and once as the class's, which is the sort of
      // thing that makes people stop trusting a list.
      final day = (row['lecture_date'] as String?)?.trim();
      if (day != null && day.isNotEmpty) {
        final mine = await db.query(
          'recordings',
          columns: ['id', 'notes_markdown'],
          where: 'subject_id = ? AND date(created_at) = ? '
              'AND from_note_id IS NULL',
          whereArgs: [localId, day],
          limit: 1,
        );

        if (mine.isNotEmpty) {
          final theirs = (mine.first['notes_markdown'] as String?)?.trim();
          if (theirs != null && theirs.isNotEmpty) {
            // They already made their own notes for this class. Theirs stay
            // theirs: a recorder publishing the same lecture does not get to
            // overwrite the notes somebody wrote for themselves, and it does
            // not get to appear beside them either.
            continue;
          }
          // Recorded, but never turned into notes — the recording is still
          // sitting there waiting. The shared notes fill exactly that gap.
          await db.update(
            'recordings',
            {
              'title': row['title'] as String? ?? 'Lecture',
              'notes_markdown': notes,
              'notes_updated_at': now,
              'updated_at': now,
              'from_note_id': postId,
              'from_author': author,
            },
            where: 'id = ?',
            whereArgs: [mine.first['id']],
          );
          count++;
          names.add(author);
          continue;
        }
      }

      await db.insert('recordings', {
        'id': _uuid.v4(),
        'subject_id': localId,
        'title': row['title'] as String? ?? 'Lecture',
        'status': 'completed',
        'total_duration_ms': ((row['minutes'] as num?)?.toInt() ?? 0) * 60000,
        // Dated by when the lecture happened, not when it was shared, so it
        // files itself in the right place in the term.
        'created_at': date.toIso8601String(),
        'updated_at': now,
        'notes_markdown': notes,
        'notes_updated_at': now,
        'from_note_id': postId,
        'from_author': author,
      });
      count++;
      names.add(author);
    }
    return (count: count, names: names);
  }

  // -------------------------------------------------------------------------
  // What the CRs announced
  // -------------------------------------------------------------------------

  /// Cache each announcement, which is what puts it in Tasks and Quizzes.
  Future<({int count, Set<String> names})> _takePosts(
    Database db,
    List<dynamic> rows,
  ) async {
    var count = 0;
    final names = <String>{};

    for (final raw in rows) {
      final row = (raw as Map).cast<String, dynamic>();
      final id = row['id'] as String?;
      final classSubjectId = row['subject_id'] as String?;
      final title = (row['title'] as String?)?.trim();
      if (id == null || classSubjectId == null || title == null) continue;

      final localId = await _localSubjectId(db, classSubjectId);
      final author = (row['author'] as String?)?.trim() ?? 'your CR';

      final was = await db.query(
        'class_posts',
        columns: ['id', 'done_at'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );

      await db.insert('class_posts', {
        'id': id,
        'class_subject_id': classSubjectId,
        'subject_id': localId,
        'subject_name': row['subject'] as String?,
        'kind': (row['kind'] as String?) ?? 'notice',
        'title': title,
        'body': (row['body'] as String?)?.trim(),
        'due_at': row['due_at'] as String?,
        'author': author,
        'created_at':
            row['created_at'] as String? ?? DateTime.now().toIso8601String(),
        'edited_at': row['edited_at'] as String?,
        // Ticked off before an edit arrived: it stays ticked off. A CR fixing
        // a typo in the title should not put the work back on somebody's list.
        'done_at': was.isEmpty ? null : was.first['done_at'],
        'seen': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

      if (was.isEmpty) {
        count++;
        names.add(author);
      }
    }
    return (count: count, names: names);
  }

  // -------------------------------------------------------------------------
  // Leaving
  // -------------------------------------------------------------------------

  /// Take the class's things back out, leaving everything of the student's.
  ///
  /// Called when they drop a subject. Their own recordings in that folder,
  /// and the folder itself, stay: they recorded those, and deleting them
  /// would be the app taking somebody's work away over a membership change.
  static Future<void> removeSubject(String classSubjectId) async {
    final db = await RecordingDatabase.database;
    await db.delete(
      'timetable_slots',
      where: 'class_subject_id = ?',
      whereArgs: [classSubjectId],
    );
    await db.delete(
      'class_posts',
      where: 'class_subject_id = ?',
      whereArgs: [classSubjectId],
    );
    // Lectures somebody else shared go; anything this phone recorded has no
    // from_note_id and is untouched.
    final shared = await db.query(
      'recordings',
      columns: ['id'],
      where:
          'from_note_id IS NOT NULL AND subject_id IN '
          '(SELECT id FROM subjects WHERE class_subject_id = ?)',
      whereArgs: [classSubjectId],
    );
    for (final row in shared) {
      await db.delete('recordings', where: 'id = ?', whereArgs: [row['id']]);
    }
    // The folder stays, unlinked, because anything they recorded into it is
    // theirs — deleting it would be the app destroying somebody's work over a
    // membership change.
    //
    // Unless it is empty. A folder with nothing in it was only ever the
    // class's, and leaving it behind is litter the student has to tidy up for
    // a course they were never really in.
    final folders = await db.query(
      'subjects',
      columns: ['id'],
      where: 'class_subject_id = ?',
      whereArgs: [classSubjectId],
    );
    for (final folder in folders) {
      final id = folder['id'] as String;
      final used =
          Sqflite.firstIntValue(
            await db.rawQuery(
              'SELECT (SELECT COUNT(*) FROM recordings WHERE subject_id = ?) + '
              '(SELECT COUNT(*) FROM timetable_slots WHERE subject_id = ?)',
              [id, id],
            ),
          ) ??
          0;

      if (used == 0) {
        await db.delete('subjects', where: 'id = ?', whereArgs: [id]);
      } else {
        await db.update(
          'subjects',
          {'class_subject_id': null},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    }
  }
}
