import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:uuid/uuid.dart';

import '../../../core/services/notes_parser.dart';
import '../../recording/data/local/recording_database.dart';
import '../../subjects/data/lab_subjects.dart';
import 'class_models.dart';
import 'class_server.dart';
import 'enrolment_store.dart';

/// What one run of the populator changed, so the app can say so.
class Populated {
  const Populated({
    this.subjects = 0,
    this.lectures = 0,
    this.posts = 0,
    this.names = const [],
    this.changed = false,
    this.reached = true,
    this.work = 0,
  });

  final int subjects;
  final int lectures;
  final int posts;

  /// Who to thank, for the notification. The point of showing a name is that
  /// doing the work for the class is otherwise invisible.
  final List<String> names;

  /// Whether anything on this phone is different now: something new, but also
  /// a corrected deadline, a moved class or a withdrawn lecture. None of those
  /// deserve a notification, and all of them have to redraw the screen.
  final bool changed;

  /// Whether the class answered. When it did not, this phone still has
  /// everything it had, and somebody who asked is owed that sentence.
  final bool reached;

  /// How many of [posts] are something to do.
  final int work;

  /// Something new turned up, worth telling somebody about.
  bool get anything => subjects > 0 || lectures > 0 || posts > 0;
}

/// One page of the class feed, asked for from [since].
typedef FeedPage =
    Future<Map<String, dynamic>> Function(String? since, int limit);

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
///
/// Two rules it never breaks. It does not delete or overwrite anything the
/// student made: their recordings, notes they pasted, a folder they renamed,
/// a class they took off their timetable, a lecture they deleted. And running
/// it again, from any point, changes nothing that is already right, so it can
/// safely start over from the beginning whenever it is unsure.
class ClassPopulator {
  const ClassPopulator();

  /// How far the feed has been read.
  ///
  /// "v2" so that every phone reads the class from the beginning once. The
  /// version before this could step over a lecture for good, when more than a
  /// page of them was waiting or when a CR approved a subject late, and the
  /// phone had no way of knowing it was missing one.
  static const _sinceKey = 'classFeedSince.v2';

  /// The subjects [_sinceKey] is true of.
  static const _coveredKey = 'classFeedSubjects';

  /// Lectures per request. Forty of them with their notes is a few hundred
  /// kilobytes, which a phone on a bad connection can still finish.
  static const _pageSize = 40;

  /// How many pages one run will fetch. A whole term is caught up over two or
  /// three launches rather than holding the first one open for a minute.
  static const _maxPages = 5;

  /// Older than this when it first reaches a phone, an announcement arrives
  /// already read. Somebody joining in week nine should not be told that a
  /// class was cancelled in week two.
  static const _newsLasts = Duration(days: 7);

  static const _uuid = Uuid();

  /// A run already in progress, if there is one.
  ///
  /// This is started from several places — once the app is on screen, when it
  /// comes back to the front, when a list is pulled down, and after joining a
  /// class — and they can overlap. One at a time, or two of them write the
  /// same timetable at once.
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
    // No signal, or not the same person as before. Everything the phone
    // already has is still true, and removing any of it now would empty
    // somebody's timetable because of one bad minute of reception.
    if (enrolled == null) return const Populated(reached: false);

    final client = ClassServer.client;
    if (client == null) return const Populated(reached: false);

    return fill(
      enrolled.where((s) => s.isApproved).toList(),
      page: (since, limit) async {
        // Version 2 also sends corrected lectures again and says what was
        // taken back. A class server from before it does not know the
        // argument, and gets asked the old way.
        Future<Object?> ask(Map<String, Object?> params) => client
            .rpc('my_feed', params: params)
            // Longer than a tap waits: this is up to forty lectures, and
            // nobody is watching it.
            .timeout(ClassServer.patience * 3);
        final params = {'p_since': since, 'p_limit': limit};
        Object? feed;
        try {
          feed = await ask({...params, 'p_version': 2});
        } on PostgrestException catch (e) {
          if (e.code != 'PGRST202') rethrow;
          feed = await ask(params);
        }
        return (feed as Map).cast<String, dynamic>();
      },
    );
  }

  /// Bring this phone in line with [approved], then read the feed.
  ///
  /// Apart from [_run] so a test can hand it a class without a server.
  @visibleForTesting
  Future<Populated> fill(
    List<EnrolledSubject> approved, {
    required FeedPage page,
  }) async {
    final db = await RecordingDatabase.database;
    var changed = await _dropWhatIsGone(db, approved);
    if (approved.isEmpty) return Populated(changed: changed);

    final subjects = await _syncSubjects(db, approved);
    changed = subjects.changed || changed;
    changed = await _syncTimetable(db, approved) || changed;

    final byId = {for (final s in approved) s.subjectId: s};
    var lectureCount = 0;
    var postCount = 0;
    var workCount = 0;
    final names = <String>{};

    Populated soFar({bool reached = true}) => Populated(
      reached: reached,
      subjects: subjects.added,
      lectures: lectureCount,
      posts: postCount,
      work: workCount,
      names: names.toList(),
      changed: changed || lectureCount > 0 || postCount > 0,
    );

    try {
      final prefs = await SharedPreferences.getInstance();
      var from = await _startFrom(prefs, byId.keys.toSet());

      // A page at a time. A student joining mid-term has a whole term of
      // lectures waiting, and asking for all of it at once is a two-megabyte
      // reply to a phone on one bar. Each page is written and remembered
      // before the next is asked for, so a lost connection costs that page
      // and nothing before it.
      for (var i = 0; i < _maxPages; i++) {
        final map = await page(from, _pageSize);

        // All of a page or none of it. Written row by row, a phone switched
        // off half way through would remember neither where it had got to nor
        // that it had already said "3 new lectures".
        await db.transaction((txn) async {
          final gone = await _takeGone(txn, _list(map['gone']));
          final lectures = await _takeLectures(
            txn,
            _list(map['lectures']),
            byId,
          );
          final posts = await _takePosts(txn, _list(map['posts']));
          lectureCount += lectures.count;
          postCount += posts.count;
          workCount += posts.work;
          names.addAll({...lectures.names, ...posts.names});
          changed = changed || gone || lectures.changed || posts.changed;
        });

        final mark = markOf(map);
        // Nothing to remember, or the same page again: asking once more would
        // go round for ever.
        if (mark == null || mark == from) break;
        await prefs.setString(_sinceKey, mark);
        from = mark;

        if (map['more'] != true) break;
      }
      return soFar();
    } catch (e) {
      // Whatever already landed is kept, and the mark is already past it.
      debugPrint('ClassPopulator: could not read the feed ($e)');
      return soFar(reached: false);
    }
  }

  static List<dynamic> _list(Object? value) => value is List ? value : const [];

  /// Where to carry on from after this page.
  ///
  /// Remembered as the newest row actually received, not as "now": anything
  /// written while the page was in flight is then still ahead of the mark and
  /// arrives next time, rather than being skipped.
  ///
  /// The first version of the server took the newest of the lectures and the
  /// announcements. With more than a page of lectures waiting, one recent
  /// announcement put the mark past all the lectures that had not been sent
  /// yet. So unless the server says it knows better, a full page of lectures
  /// is only marked as far as its own last lecture.
  @visibleForTesting
  static String? markOf(Map<String, dynamic> page) {
    final through = (page['through'] ?? page['now']) as String?;
    if (page['more'] != true || page['v'] != null) return through;

    final last = _list(page['lectures']).lastOrNull;
    return (last is Map ? last['created_at'] as String? : null) ?? through;
  }

  /// Where to start reading.
  ///
  /// The mark says "everything up to here has arrived", which is only true of
  /// the subjects this phone was in at the time. A CR letting somebody into a
  /// fifth course in week six is not telling the phone about lectures one to
  /// eleven, so a subject the mark has never covered means starting again.
  Future<String?> _startFrom(SharedPreferences prefs, Set<String> now) async {
    final covered = (prefs.getStringList(_coveredKey) ?? const []).toSet();
    // In this order: killed between the two, the phone starts over again next
    // time instead of believing it has read something it has not.
    if (!covered.containsAll(now)) await prefs.remove(_sinceKey);
    if (!setEquals(covered, now)) {
      await prefs.setStringList(_coveredKey, now.toList());
    }
    return prefs.getString(_sinceKey);
  }

  /// Start again from the beginning on the next run.
  static Future<void> forgetWhereWeGotTo() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sinceKey);
    await prefs.remove(_coveredKey);
  }

  /// Bring back the class's lectures somebody deleted from one subject.
  ///
  /// Returns how many there were; they arrive on the next run.
  static Future<int> undelete(String classSubjectId) async {
    final db = await RecordingDatabase.database;
    final count = await db.delete(
      'class_gone',
      where: 'class_subject_id = ?',
      whereArgs: [classSubjectId],
    );
    if (count > 0) await forgetWhereWeGotTo();
    return count;
  }

  // -------------------------------------------------------------------------
  // Subjects
  // -------------------------------------------------------------------------

  /// Stop following anything the class no longer has.
  ///
  /// A CR deleting a subject, or taking somebody out of one, has to reach the
  /// phones — otherwise a course sits on forty timetables for the rest of the
  /// term, firing reminders for a class that is not happening.
  ///
  /// The notes stay. This also runs at the end of a term, when a CR clears the
  /// class out to make the next one, and that is the week before the exams.
  ///
  /// Only ever called with a list that genuinely came from the server; see
  /// [ClassServer.fetchMine].
  Future<bool> _dropWhatIsGone(
    Database db,
    List<EnrolledSubject> approved,
  ) async {
    final keep = {
      for (final s in approved) s.subjectId,
      ...await EnrolmentStore.heldOver(),
    };
    final linked = await db.query(
      'subjects',
      columns: ['class_subject_id'],
      where: 'class_subject_id IS NOT NULL',
    );
    var dropped = false;
    for (final row in linked) {
      final id = row['class_subject_id'] as String;
      if (keep.contains(id)) continue;
      await removeSubject(id);
      dropped = true;
    }
    return dropped;
  }

  /// What the folder for [subject] is called on this phone.
  ///
  /// A CR may well add "Computer Networks" twice, once ticked as the lab, and
  /// two folders with one name cannot be told apart.
  static String _folderName(EnrolledSubject subject) =>
      subject.isLab && !LabSubjects.soundsLikeLab(subject.name)
      ? LabSubjects.labName(subject.name)
      : subject.name;

  /// Make sure every class subject has a folder on this phone.
  ///
  /// Matched by name first. A student who already recorded "Advanced Database
  /// Systems" themselves should get the class's lectures in that same folder,
  /// not a second one beside it with the same name.
  ///
  /// A subject the class has ended is filed away under the name the class
  /// had then, with everything in it, and comes back if the CR brings it
  /// back. It never takes over a folder of this semester's by its name.
  Future<({int added, bool changed})> _syncSubjects(
    Database db,
    List<EnrolledSubject> approved,
  ) => db.transaction((txn) async {
    var added = 0;
    var changed = false;
    final now = DateTime.now().toIso8601String();

    for (final subject in approved) {
      final name = _folderName(subject);
      final linked = await txn.query(
        'subjects',
        columns: ['id', 'name', 'teacher', 'class_name', 'ended_as'],
        where: 'class_subject_id = ?',
        whereArgs: [subject.subjectId],
        limit: 1,
      );

      if (linked.isNotEmpty) {
        // Already linked: keep the name and teacher in step, since a CR
        // correcting a course name should correct it everywhere — except on a
        // phone whose owner calls it something else.
        final row = linked.first;
        final was = row['class_name'] as String?;
        final theirName = was != null && row['name'] != was;
        final filed = row['ended_as'] != null;
        final update = {
          if (!theirName && row['name'] != name) 'name': name,
          if (was != name) 'class_name': name,
          if (subject.teacher != null && row['teacher'] != subject.teacher)
            'teacher': subject.teacher,
          if (subject.isEnded && !filed) ...{
            'ended_as': subject.endedAs,
            'ended_at': (subject.endedAt ?? DateTime.now()).toIso8601String(),
          },
          if (!subject.isEnded && filed) ...{
            'ended_as': null,
            'ended_at': null,
          },
        };
        if (update.isEmpty) continue;
        await txn.update(
          'subjects',
          {...update, 'updated_at': now},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
        changed = true;
        continue;
      }

      // Ended before this phone ever had it: a folder of its own, already
      // filed away, and not news.
      if (subject.isEnded) {
        await txn.insert('subjects', {
          'id': _uuid.v4(),
          'name': name,
          'color': subject.color,
          'teacher': subject.teacher,
          'class_subject_id': subject.subjectId,
          'class_name': name,
          'ended_as': subject.endedAs,
          'ended_at': (subject.endedAt ?? DateTime.now()).toIso8601String(),
          'created_at': now,
          'updated_at': now,
        });
        changed = true;
        continue;
      }

      // Not a folder filed away with an earlier semester: "Machine Learning"
      // this term is not last term's.
      final sameName = await txn.query(
        'subjects',
        columns: ['id'],
        where:
            'lower(trim(name)) = ? AND class_subject_id IS NULL AND id <> ? '
            'AND ended_as IS NULL',
        whereArgs: [
          name.trim().toLowerCase(),
          RecordingDatabase.unsortedSubjectId,
        ],
        limit: 1,
      );

      if (sameName.isNotEmpty) {
        await txn.update(
          'subjects',
          {
            'class_subject_id': subject.subjectId,
            'class_name': name,
            if (subject.teacher != null) 'teacher': subject.teacher,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [sameName.first['id']],
        );
        changed = true;
        continue;
      }

      await txn.insert('subjects', {
        'id': _uuid.v4(),
        'name': name,
        'color': subject.color,
        'teacher': subject.teacher,
        'class_subject_id': subject.subjectId,
        'class_name': name,
        'created_at': now,
        'updated_at': now,
      });
      added++;
      changed = true;
    }

    // A lab belongs beside its course. Done once they all exist, because the
    // class lists them in no particular order.
    for (final lab in approved.where((s) => s.isLab)) {
      final labId = await _localSubjectId(txn, lab.subjectId);
      final course = LabSubjects.withoutLab(lab.name).toLowerCase();
      for (final theory in approved) {
        if (theory.isLab || theory.name.trim().toLowerCase() != course) {
          continue;
        }
        // This semester's lab with this semester's course.
        if (theory.endedAs != lab.endedAs) continue;
        final theoryId = await _localSubjectId(txn, theory.subjectId);
        if (labId == null || theoryId == null || labId == theoryId) continue;
        final linked = await txn.update(
          'subjects',
          {'lab_of': theoryId},
          where: 'id = ? AND lab_of IS NULL',
          whereArgs: [labId],
        );
        changed = changed || linked > 0;
        break;
      }
    }
    return (added: added, changed: changed);
  });

  /// The local subject id for a class subject, if there is one.
  Future<String?> _localSubjectId(
    DatabaseExecutor db,
    String classSubjectId,
  ) async {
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

  /// Match the class's weekly slots, leaving the student's own alone.
  ///
  /// This is the single biggest thing a class gives somebody: they never type
  /// a timetable, and when a room changes it changes on forty phones. Only
  /// rows carrying a `class_subject_id` are touched — anything they added
  /// themselves stays, even for the same subject.
  @visibleForTesting
  Future<bool> syncTimetableForTesting(List<EnrolledSubject> approved) async =>
      _syncTimetable(await RecordingDatabase.database, approved);

  /// Each row keeps its id for as long as the class is on.
  ///
  /// They used to be deleted and written again at every launch. A reminder
  /// already waiting in Android carries the id of the row it was made from,
  /// so by the time it fired there was no such class: tapping "Linear Algebra
  /// starts in 2 min" opened the recorder on nothing, and the lecture was not
  /// recorded. It also turned back on every reminder somebody had turned off.
  Future<bool> _syncTimetable(
    Database db,
    List<EnrolledSubject> approved,
  ) => db.transaction((txn) async {
    var changed = false;
    final now = DateTime.now().toIso8601String();

    for (final subject in approved) {
      final localId = await _localSubjectId(txn, subject.subjectId);
      if (localId == null) continue;

      final have = [
        ...await txn.query(
          'timetable_slots',
          where: 'class_subject_id = ?',
          whereArgs: [subject.subjectId],
        ),
      ];
      // The same class twice in one list is a slip, not two lectures. An
      // ended subject meets no more, whatever an old server still sends.
      final want = {
        if (!subject.isEnded)
          for (final s in subject.slots) (s.weekday, s.startMinute): s,
      }.values.toList();

      Map<String, Object?> rowFor(ClassSlot slot) => {
        'subject_id': localId,
        'class_subject_id': subject.subjectId,
        'weekday': slot.weekday,
        'start_minute': slot.startMinute,
        'end_minute': slot.endMinute,
        'room': slot.room,
        'is_lab': subject.isLab ? 1 : 0,
      };

      Future<void> settle(Map<String, Object?> row, ClassSlot slot) async {
        final target = rowFor(slot);
        have.remove(row);
        want.remove(slot);
        if (target.entries.every((e) => row[e.key] == e.value)) return;
        await txn.update(
          'timetable_slots',
          target,
          where: 'id = ?',
          whereArgs: [row['id']],
        );
        changed = true;
      }

      // Still at the same time: at most the room or the end has changed.
      for (final slot in [...want]) {
        final row = have
            .where(
              (r) =>
                  r['weekday'] == slot.weekday &&
                  r['start_minute'] == slot.startMinute,
            )
            .firstOrNull;
        if (row != null) await settle(row, slot);
      }
      // Moved to another hour that day: the same class, so it keeps whether
      // they wanted a reminder for it, or go to it at all. On another day it
      // is treated as a new one, because assuming somebody skips a class they
      // have never seen is how they miss it.
      for (final slot in [...want]) {
        final row = have.where((r) => r['weekday'] == slot.weekday).firstOrNull;
        if (row != null) await settle(row, slot);
      }
      for (final row in have) {
        await txn.delete(
          'timetable_slots',
          where: 'id = ?',
          whereArgs: [row['id']],
        );
        changed = true;
      }

      for (final slot in want) {
        // The same class, already on their timetable because they typed or
        // imported it themselves before joining. Keeping both shows the
        // lecture twice and, worse, fires two reminders for it — so theirs
        // becomes the class's, which is the one that keeps updating. Only an
        // exact match on the day and the start: anything else is a different
        // class they know about and we do not.
        final own = await txn.query(
          'timetable_slots',
          columns: ['id', 'room'],
          where:
              'subject_id = ? AND class_subject_id IS NULL '
              'AND weekday = ? AND start_minute = ?',
          whereArgs: [localId, slot.weekday, slot.startMinute],
        );

        if (own.isEmpty) {
          await txn.insert('timetable_slots', {
            'id': _uuid.v4(),
            ...rowFor(slot),
            'remind': 1,
            'created_at': now,
          });
        } else {
          await txn.update(
            'timetable_slots',
            {...rowFor(slot), 'room': slot.room ?? own.first['room']},
            where: 'id = ?',
            whereArgs: [own.first['id']],
          );
          for (final extra in own.skip(1)) {
            await txn.delete(
              'timetable_slots',
              where: 'id = ?',
              whereArgs: [extra['id']],
            );
          }
        }
        changed = true;
      }
    }
    return changed;
  });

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
  Future<({int count, Set<String> names, bool changed})> _takeLectures(
    DatabaseExecutor db,
    List<dynamic> rows,
    Map<String, EnrolledSubject> subjects,
  ) async {
    var count = 0;
    var changed = false;
    final names = <String>{};
    final deleted = {
      for (final row in await db.query('class_gone', columns: ['id']))
        row['id'] as String,
    };

    for (final raw in rows) {
      final row = (raw as Map).cast<String, dynamic>();
      final postId = row['id'] as String?;
      final classSubjectId = row['subject_id'] as String?;
      if (postId == null || classSubjectId == null) continue;
      // Every box empty: the ticks in it are whoever wrote it getting on with
      // their own work, and nobody else has done theirs yet.
      // Lectures shared before the app cut transcripts out can still carry
      // one; it is not taken into this phone either.
      final notes = NotesParser.untickAll(
        NotesParser.withoutTranscript(row['notes'] as String? ?? ''),
      ).trim();
      if (notes.isEmpty) continue;

      // Their own lecture coming back to them. They already have it.
      if (row['author_is_me'] == true) continue;
      // One they threw away.
      if (deleted.contains(postId)) continue;

      final localId = await _localSubjectId(db, classSubjectId);
      if (localId == null) continue;

      final author = _nonEmpty(row['author']) ?? 'a classmate';
      final title = _nonEmpty(row['title']) ?? 'Lecture';
      final now = DateTime.now().toIso8601String();

      final existing = await db.query(
        'recordings',
        columns: ['id', 'notes_markdown', 'notes_mine'],
        where: 'from_note_id = ?',
        whereArgs: [postId],
        limit: 1,
      );

      if (existing.isNotEmpty) {
        // Republished — a recorder fixing a bad paste. The notes are replaced
        // rather than a second lecture appearing for the same day, unless
        // they have since pasted their own over the top.
        if (existing.first['notes_mine'] == 1) continue;
        final had = existing.first['notes_markdown'] as String? ?? '';
        final fresh = NotesParser.carryTicks(from: had, to: notes);
        if (fresh == had) continue;
        await db.update(
          'recordings',
          {
            'title': title,
            'notes_markdown': fresh,
            'notes_updated_at': now,
            'updated_at': now,
            'from_author': author,
          },
          where: 'id = ?',
          whereArgs: [existing.first['id']],
        );
        changed = true;
        continue;
      }

      final day = _dayOf(row, subjects[classSubjectId]);

      // Not seen before as a class lecture — but this phone may have recorded
      // the very same class itself. Somebody who records a lecture and then
      // has it published by a recorder would otherwise find it twice in their
      // subject, once as theirs and once as the class's, which is the sort of
      // thing that makes people stop trusting a list.
      final mine = await _recordedHere(db, localId, day);
      if (mine.any((r) => _nonEmpty(r['notes_markdown']) != null)) {
        // They already made their own notes for this class. Theirs stay
        // theirs: a recorder publishing the same lecture does not get to
        // overwrite the notes somebody wrote for themselves, and it does not
        // get to appear beside them either.
        continue;
      }
      if (mine.isNotEmpty) {
        // Recorded, but never turned into notes — the recording is still
        // sitting there waiting. The shared notes fill exactly that gap. With
        // several short ones, the longest is the lecture and the rest are the
        // false starts.
        final gap = mine.first;
        await db.update(
          'recordings',
          {
            if (isAutomaticTitle(gap['title'] as String? ?? '')) 'title': title,
            'notes_markdown': notes,
            'notes_updated_at': now,
            'updated_at': now,
            'notes_mine': 0,
            'from_note_id': postId,
            'from_author': author,
          },
          where: 'id = ?',
          whereArgs: [gap['id']],
        );
        count++;
        names.add(author);
        continue;
      }

      await db.insert('recordings', {
        'id': _uuid.v4(),
        'subject_id': localId,
        'title': title,
        'status': 'completed',
        'total_duration_ms': ((row['minutes'] as num?)?.toInt() ?? 0) * 60000,
        // Dated by when the lecture happened, not when it was shared, so it
        // files itself in the right place in the term.
        'created_at': day.at.toIso8601String(),
        'updated_at': now,
        'notes_markdown': notes,
        'notes_updated_at': now,
        'from_note_id': postId,
        'from_author': author,
      });
      count++;
      names.add(author);
    }
    return (count: count, names: names, changed: changed);
  }

  static String? _nonEmpty(Object? value) {
    final text = value is String ? value.trim() : '';
    return text.isEmpty ? null : text;
  }

  /// When a shared lecture happened, and which of that day's classes it was.
  ///
  /// A lecture is published with a date. The time comes from whoever recorded
  /// it when the server passes it on, and from the timetable when that day has
  /// only one class it could have been. With two classes that day and nothing
  /// to say which, `meeting` is null: a guess here would put the morning's
  /// notes on the afternoon's recording.
  static ({DateTime at, List<ClassSlot> classes, int? meeting}) _dayOf(
    Map<String, dynamic> row,
    EnrolledSubject? subject,
  ) {
    final date =
        DateTime.tryParse(row['lecture_date'] as String? ?? '') ??
        DateTime.now();
    final classes = [
      for (final s in subject?.slots ?? const <ClassSlot>[])
        if (s.weekday == date.weekday) s,
    ]..sort((a, b) => a.startMinute.compareTo(b.startMinute));

    final started = (row['start_minute'] as num?)?.toInt();
    final minute =
        started ?? (classes.length == 1 ? classes.single.startMinute : null);
    return (
      at: DateTime(date.year, date.month, date.day, 0, minute ?? 0),
      classes: classes,
      meeting: classes.length < 2
          ? 0
          : started == null
          ? null
          : meetingAt(classes, started),
    );
  }

  /// Which of a day's [classes] something at [minute] belongs to: the one that
  /// starts nearest to it.
  static int meetingAt(List<ClassSlot> classes, int minute) {
    var best = 0;
    for (var i = 1; i < classes.length; i++) {
      if ((classes[i].startMinute - minute).abs() <
          (classes[best].startMinute - minute).abs()) {
        best = i;
      }
    }
    return best;
  }

  /// What this phone recorded of the same class itself, longest first.
  Future<List<Map<String, Object?>>> _recordedHere(
    DatabaseExecutor db,
    String localSubjectId,
    ({DateTime at, List<ClassSlot> classes, int? meeting}) day,
  ) async {
    if (day.meeting == null) return const [];
    final rows = await db.query(
      'recordings',
      columns: ['id', 'title', 'notes_markdown', 'created_at'],
      where: 'subject_id = ? AND date(created_at) = ? AND from_note_id IS NULL',
      whereArgs: [
        localSubjectId,
        '${day.at.year.toString().padLeft(4, '0')}-'
            '${day.at.month.toString().padLeft(2, '0')}-'
            '${day.at.day.toString().padLeft(2, '0')}',
      ],
      orderBy: 'total_duration_ms DESC',
    );
    if (day.classes.length < 2) return rows;
    return [
      for (final row in rows)
        if (DateTime.tryParse(row['created_at'] as String? ?? '')
            case final started?)
          if (meetingAt(day.classes, started.hour * 60 + started.minute) ==
              day.meeting)
            row,
    ];
  }

  /// Whether the app made this title up rather than the student.
  ///
  /// "Recording 21/9 8:30" and "Linear Algebra · Mon 21 Sep" are nobody's
  /// words, so the class's title is an improvement. Anything else was typed.
  @visibleForTesting
  static bool isAutomaticTitle(String title) => _automaticTitle.hasMatch(title);

  static final _automaticTitle = RegExp(
    r'^\s*$'
    r'|^Recording \d{1,2}/\d{1,2} \d{1,2}:\d{2}$'
    r'| · (?:Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d{1,2} '
    r'(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)$',
  );

  // -------------------------------------------------------------------------
  // What the CRs announced
  // -------------------------------------------------------------------------

  /// Cache each announcement, which is what puts it in Tasks and Quizzes.
  Future<({int count, int work, Set<String> names, bool changed})> _takePosts(
    DatabaseExecutor db,
    List<dynamic> rows,
  ) async {
    var count = 0;
    var work = 0;
    var changed = false;
    final names = <String>{};

    for (final raw in rows) {
      final row = (raw as Map).cast<String, dynamic>();
      final id = row['id'] as String?;
      final classSubjectId = row['subject_id'] as String?;
      final title = _nonEmpty(row['title']);
      if (id == null || classSubjectId == null || title == null) continue;

      final author = _nonEmpty(row['author']) ?? 'your CR';
      final createdAt =
          row['created_at'] as String? ?? DateTime.now().toIso8601String();
      final post = <String, Object?>{
        'class_subject_id': classSubjectId,
        'subject_id': await _localSubjectId(db, classSubjectId),
        'subject_name': row['subject'] as String?,
        'kind': (row['kind'] as String?) ?? 'notice',
        'title': title,
        'body': _nonEmpty(row['body']),
        'due_at': row['due_at'] as String?,
        'author': author,
        'created_at': createdAt,
        'edited_at': row['edited_at'] as String?,
      };

      final was = await db.query(
        'class_posts',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );

      if (was.isEmpty) {
        final posted = DateTime.tryParse(createdAt);
        final old =
            posted != null && DateTime.now().difference(posted) > _newsLasts;
        await db.insert('class_posts', {
          'id': id,
          ...post,
          'seen': old ? 1 : 0,
        });
        if (old) {
          changed = true;
          continue;
        }
        count++;
        if (post['kind'] == 'assignment' || post['kind'] == 'quiz') work++;
        names.add(author);
        continue;
      }

      // The same thing again, as when the class is read from the beginning.
      if (post.entries.every((e) => was.first[e.key] == e.value)) continue;

      // Edited. Ticked off before the edit arrived: it stays ticked off. A CR
      // fixing a typo in the title should not put the work back on somebody's
      // list. But it is news again.
      final edited = was.first['edited_at'] != post['edited_at'];
      await db.update(
        'class_posts',
        {...post, if (edited) 'seen': 0},
        where: 'id = ?',
        whereArgs: [id],
      );
      changed = true;
    }
    return (count: count, work: work, names: names, changed: changed);
  }

  // -------------------------------------------------------------------------
  // What the class took back
  // -------------------------------------------------------------------------

  /// Take away what somebody in the class has deleted.
  ///
  /// Without this a wrong deadline is on fifty phones for good: the CR deletes
  /// the announcement, sees it go, and nobody else does.
  Future<bool> _takeGone(DatabaseExecutor db, List<dynamic> rows) async {
    var changed = false;
    for (final raw in rows) {
      final id = (raw as Map)['id'] as String?;
      if (id == null) continue;
      final posts = await db.delete(
        'class_posts',
        where: 'id = ?',
        whereArgs: [id],
      );
      final lectures = await db.query(
        'recordings',
        columns: ['id', 'notes_mine'],
        where: 'from_note_id = ?',
        whereArgs: [id],
      );
      for (final row in lectures) {
        await _withdraw(db, row);
      }
      changed = changed || posts > 0 || lectures.isNotEmpty;
    }
    return changed;
  }

  /// Take the class's notes back out of one lecture.
  ///
  /// The whole lecture goes when the class made it. When this phone recorded
  /// it, only the notes were ever the class's, so the recording goes back to
  /// waiting for some. When they have pasted their own, nothing goes.
  static Future<void> _withdraw(
    DatabaseExecutor db,
    Map<String, Object?> row,
  ) async {
    final id = row['id'] as String;
    const unlink = {'from_note_id': null, 'from_author': null};

    if (row['notes_mine'] == 1) {
      await db.update('recordings', unlink, where: 'id = ?', whereArgs: [id]);
    } else if (await _madeHere(db, id)) {
      await db.update(
        'recordings',
        {...unlink, 'notes_markdown': null, 'notes_updated_at': null},
        where: 'id = ?',
        whereArgs: [id],
      );
    } else {
      await db.delete('recordings', where: 'id = ?', whereArgs: [id]);
    }
  }

  /// Whether this phone recorded [recordingId], rather than being given it.
  static Future<bool> _madeHere(DatabaseExecutor db, String recordingId) async {
    final files =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT (SELECT COUNT(*) FROM audio_chunks WHERE recording_id = ?)'
            ' + (SELECT COUNT(*) FROM photos WHERE recording_id = ?)',
            [recordingId, recordingId],
          ),
        ) ??
        0;
    return files > 0;
  }

  // -------------------------------------------------------------------------
  // Leaving
  // -------------------------------------------------------------------------

  /// Stop following a class subject.
  ///
  /// Its weekly classes and announcements go, because they are about a class
  /// this phone is no longer in. The lectures stay, as ordinary lectures of
  /// theirs, unless they asked for the class's [notes] to go too — and even
  /// then, not one they recorded or rewrote themselves.
  static Future<void> removeSubject(
    String classSubjectId, {
    bool notes = false,
  }) async {
    final db = await RecordingDatabase.database;
    await db.transaction((txn) async {
      for (final table in ['timetable_slots', 'class_posts', 'class_gone']) {
        await txn.delete(
          table,
          where: 'class_subject_id = ?',
          whereArgs: [classSubjectId],
        );
      }

      if (notes) {
        final shared = await txn.query(
          'recordings',
          columns: ['id', 'notes_mine'],
          where:
              'from_note_id IS NOT NULL AND subject_id IN '
              '(SELECT id FROM subjects WHERE class_subject_id = ?)',
          whereArgs: [classSubjectId],
        );
        for (final row in shared) {
          if (await _madeHere(txn, row['id'] as String)) continue;
          await _withdraw(txn, row);
        }
      }

      // The folder stays, unlinked, because anything in it is theirs —
      // deleting it would be the app destroying somebody's work over a
      // membership change.
      //
      // Unless it is empty. A folder with nothing in it was only ever the
      // class's, and leaving it behind is litter the student has to tidy up
      // for a course they were never really in.
      final folders = await txn.query(
        'subjects',
        columns: ['id'],
        where: 'class_subject_id = ?',
        whereArgs: [classSubjectId],
      );
      for (final folder in folders) {
        final id = folder['id'] as String;
        final used =
            Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT (SELECT COUNT(*) FROM recordings WHERE subject_id = ?)'
                ' + (SELECT COUNT(*) FROM timetable_slots WHERE subject_id = ?)',
                [id, id],
              ),
            ) ??
            0;

        if (used == 0) {
          await txn.update(
            'subjects',
            {'lab_of': null},
            where: 'lab_of = ?',
            whereArgs: [id],
          );
          await txn.delete('subjects', where: 'id = ?', whereArgs: [id]);
        } else {
          await txn.update(
            'subjects',
            {'class_subject_id': null, 'class_name': null},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }
    });
    await _uncover(classSubjectId);
  }

  /// Forget where the class feed was up to, for every subject. For a deleted
  /// account: whoever joins on this phone next is a new person and should be
  /// read the class from the beginning.
  static Future<void> forgetFeed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sinceKey);
    await prefs.remove(_coveredKey);
  }

  /// Forget that [classSubjectId] has been read, so coming back to it reads
  /// all of it again.
  static Future<void> _uncover(String classSubjectId) async {
    final prefs = await SharedPreferences.getInstance();
    final covered = prefs.getStringList(_coveredKey);
    if (covered == null || !covered.remove(classSubjectId)) return;
    await prefs.setStringList(_coveredKey, covered);
  }
}
