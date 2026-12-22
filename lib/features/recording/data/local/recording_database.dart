import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../../../subjects/data/lab_subjects.dart';

/// The app's only store. Everything lives on the device.
///
/// There is no backend: subjects, recordings, chunk metadata, notes and
/// transcripts are all here, so the app works with no network and no account.
class RecordingDatabase {
  static Database? _database;
  static const String _dbName = 'lecto_recordings.db';

  /// 2: added `timetable_slots` for class reminders.
  /// 3: subjects gained `lab_of` and `teacher`; lab classes moved into their
  ///    own lab subjects.
  static const int _dbVersion = 15;

  @visibleForTesting
  static int get version => _dbVersion;

  /// Subject used when a recording is started without picking one.
  static const String unsortedSubjectId = 'unsorted';

  static Future<Database> get database async {
    _database ??= await _initDatabase();
    return _database!;
  }

  /// Point the app at a database a test built, and put it back afterwards.
  ///
  /// The alternative is threading a Database through every call that touches
  /// storage, which is a lot of plumbing for the one thing tests need.
  @visibleForTesting
  static void overrideForTesting(Database? db) => _database = db;

  /// Build the schema a fresh install gets, for tests that need the real one.
  @visibleForTesting
  static Future<void> createForTesting(Database db) =>
      _onCreate(db, _dbVersion);

  static Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, _dbName);

    return openDatabase(
      path,
      version: _dbVersion,
      onCreate: _onCreate,
      onUpgrade: upgrade,
    );
  }

  /// Every CREATE below says IF NOT EXISTS, and every ALTER goes through
  /// [_addColumn], for the same reason: a migration step is not guaranteed to
  /// run exactly once.
  ///
  /// Add a column only if it is not already there.
  ///
  /// SQLite has no `ADD COLUMN IF NOT EXISTS`, and a migration is not
  /// guaranteed to run exactly once: if the process is killed between the last
  /// statement and the version being written, every later launch replays the
  /// whole step. A bare ALTER then throws "duplicate column name", the open
  /// fails, and the app shows an empty database to somebody whose lectures are
  /// all still sitting there.
  ///
  /// That happened. Every ALTER below goes through here now.
  static Future<void> _addColumn(
    DatabaseExecutor db,
    String table,
    String column,
    String type,
  ) async {
    final existing = await db.rawQuery('PRAGMA table_info($table)');
    if (existing.any((c) => c['name'] == column)) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
  }

  @visibleForTesting
  static Future<void> upgrade(Database db, int from, int to) async {
    // `to` is honoured as well as `from`. In the app they are always the
    // current version, but a test that upgrades 2 to 3 means only that step,
    // and running the later ones against a version-2 schema fails in ways
    // that say nothing about the step being tested.
    bool step(int version) => from < version && to >= version;

    if (step(2)) await _createTimetable(db);
    // sqflite already runs this in a transaction: all of it, or none.
    if (step(3)) {
      await _addColumn(db, 'subjects', 'lab_of', 'TEXT');
      await _addColumn(db, 'subjects', 'teacher', 'TEXT');
      await LabSubjects.splitTimetableLabs(db);
    }
    if (step(4)) await _createGroupTables(db);
    // When the student went over this lecture. Null means it is still waiting,
    // which is what the study reminder counts.
    if (step(5)) {
      await _addColumn(db, 'recordings', 'studied_at', 'TEXT');
    }
    if (step(6)) await _createClassSpaceTables(db);
    // v6 shipped with this column called `notified`, and it was renamed to
    // `urgent` while v6 was already on a device. A migration that has run
    // anywhere is immutable — CREATE TABLE IF NOT EXISTS silently does
    // nothing, so the rename never reached the phone and every read failed
    // with "no such column". Hence a new version rather than an edit.
    //
    // Dropping is safe: this table is only a cache of what the server holds,
    // and the next sync refills it.
    if (step(7)) {
      await db.execute('DROP TABLE IF EXISTS class_announcements');
      await _createClassSpaceTables(db);
    }
    if (step(8)) await _createSharedNotesTable(db);
    // A lecture taken from a classmate: whose it was, and which shared note
    // it came from so the same one is never taken twice.
    if (step(9)) {
      await _addColumn(db, 'recordings', 'from_note_id', 'TEXT');
      await _addColumn(db, 'recordings', 'from_author', 'TEXT');
    }
    if (step(10)) await _purgeSampleData(db);
    if (step(11)) await _purgeTakenLectures(db);
    // The WhatsApp groups feature is gone. Reading every notification on the
    // phone is what Play Protect hard-blocked a sideloaded Lecto over, and a
    // CR typing an announcement into the app says the same thing with a name
    // on it. The tables go with it rather than sitting there holding a term
    // of somebody's group chat.
    if (step(12)) {
      await db.execute('DROP TABLE IF EXISTS group_messages');
      await db.execute('DROP TABLE IF EXISTS class_groups');
    }
    // The class fills the app in. Which rows came from a class has to be
    // recorded, or refreshing it would either duplicate everything or wipe
    // what the student made themselves.
    if (step(13)) {
      await db.execute('DROP TABLE IF EXISTS class_announcements');
      await db.execute('DROP TABLE IF EXISTS class_notes');
      await _addColumn(db, 'subjects', 'class_subject_id', 'TEXT');
      await _addColumn(db, 'timetable_slots', 'class_subject_id', 'TEXT');
      await _createClassPostsTable(db);
    }
    if (step(14)) await _addClassBookkeeping(db);
    if (step(15)) await _addSemesters(db);
  }

  /// Which semester a subject belongs to, once that semester is over.
  ///
  /// Null for a subject still being taken. Set to "BCS-6A" or "Fall 2026"
  /// when the class moves on, or when somebody files their own subjects away
  /// at the end of a term: the folder and every lecture in it stay, but it
  /// leaves the lists a student picks from every day.
  static Future<void> _addSemesters(DatabaseExecutor db) async {
    await _addColumn(db, 'subjects', 'ended_as', 'TEXT');
    await _addColumn(db, 'subjects', 'ended_at', 'TEXT');
  }

  /// What lets the class refresh a phone without treading on the student.
  ///
  /// Until version 14 the class simply overwrote whatever it had put there
  /// before. So a class somebody took off their timetable came back at the
  /// next launch, a lecture they deleted came back, a subject they renamed
  /// was renamed back, and notes they had pasted over the class's were
  /// replaced. Each of these remembers one thing the student decided.
  static Future<void> _addClassBookkeeping(DatabaseExecutor db) async {
    // The student pasted their own notes into this lecture, so a correction
    // from the class no longer replaces them.
    await _addColumn(
      db,
      'recordings',
      'notes_mine',
      'INTEGER NOT NULL DEFAULT 0',
    );
    // A class meeting they do not go to: the other lab group, say. Kept as a
    // hidden row rather than deleted, so the next refresh knows not to add it.
    await _addColumn(
      db,
      'timetable_slots',
      'hidden',
      'INTEGER NOT NULL DEFAULT 0',
    );
    // What the class called this subject when it last filled it in. If the
    // folder is called something else now, the student renamed it.
    await _addColumn(db, 'subjects', 'class_name', 'TEXT');
    // Lectures from the class that they deleted, so they stay deleted.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS class_gone (
        id TEXT PRIMARY KEY,
        class_subject_id TEXT,
        gone_at TEXT NOT NULL
      )
    ''');
  }

  /// What the class representatives have announced, cached on the phone.
  ///
  /// A real table rather than markdown inside a lecture, because these are
  /// not part of any lecture: a CR announces an assignment on a Tuesday for a
  /// course whose last lecture was Monday. They are read straight into Tasks
  /// and Quizzes alongside the ones parsed out of notes.
  ///
  /// `done_at` is local and personal on purpose. One student ticking off an
  /// assignment must not tick it off for the other thirty-nine.
  static Future<void> _createClassPostsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS class_posts (
        id TEXT PRIMARY KEY,
        class_subject_id TEXT NOT NULL,
        subject_id TEXT,
        subject_name TEXT,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT,
        due_at TEXT,
        author TEXT NOT NULL,
        created_at TEXT NOT NULL,
        edited_at TEXT,
        done_at TEXT,
        seen INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_class_posts_subject '
      'ON class_posts (class_subject_id)',
    );
  }

  /// Delete the lectures that came from a classmate rather than this phone.
  ///
  /// These were made by test classmates who do not exist, and each one brought
  /// its own assignments and quizzes with it — a deadline in October for an
  /// assignment nobody set. Nothing recorded on this phone is touched: the
  /// mark is `from_author`, which only a taken lecture has.
  static Future<void> _purgeTakenLectures(Database db) async {
    final taken = await db.query(
      'recordings',
      columns: ['id'],
      where: 'from_author IS NOT NULL',
    );
    if (taken.isEmpty) return;
    final ids = taken.map((r) => r['id'] as String).toList();
    final marks = List.filled(ids.length, '?').join(',');
    for (final table in ['photos', 'audio_chunks']) {
      await db.delete(table, where: 'recording_id IN ($marks)', whereArgs: ids);
    }
    await db.delete('recordings', where: 'id IN ($marks)', whereArgs: ids);
  }

  /// Delete the seeded demo lectures, for good.
  ///
  /// Six invented lectures are six invented sets of tasks and quizzes, since
  /// neither is stored — both are read out of a lecture's notes every time
  /// the screen is drawn. On a phone belonging to somebody with real classes
  /// that is not test data, it is a wrong deadline sitting next to a real one.
  ///
  /// A course the student has since put their own lecture or class into is
  /// theirs now and is left alone, as are those classes.
  static Future<void> _purgeSampleData(Database db) async {
    for (final table in ['photos', 'audio_chunks']) {
      await db.delete(table, where: "recording_id LIKE 'sample-%'");
    }
    await db.delete('recordings', where: "id LIKE 'sample-%'");
    await db.delete('timetable_slots', where: "id LIKE 'sample-%'");
    await db.delete(
      'subjects',
      where:
          "id LIKE 'sample-%' "
          'AND id NOT IN (SELECT subject_id FROM timetable_slots) '
          'AND id NOT IN (SELECT subject_id FROM recordings)',
    );
  }

  /// The class's shared lecture notes, cached for reading offline.
  ///
  /// The body is stored too, unlike the announcements cache: somebody who
  /// missed Monday reads the notes on the bus, which is where there is no
  /// signal. A term of markdown is a few hundred KB.
  static Future<void> _createSharedNotesTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS class_notes (
        id TEXT PRIMARY KEY,
        section_id TEXT NOT NULL,
        author_id TEXT,
        author_name TEXT,
        subject TEXT NOT NULL,
        lecture_date TEXT NOT NULL,
        title TEXT NOT NULL,
        created_at TEXT NOT NULL,
        has_transcript INTEGER NOT NULL DEFAULT 0,
        minutes INTEGER,
        thanks INTEGER NOT NULL DEFAULT 0,
        thanked INTEGER NOT NULL DEFAULT 0,
        is_notetaker INTEGER NOT NULL DEFAULT 0,
        body TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_class_notes_day '
      'ON class_notes (section_id, lecture_date DESC)',
    );
  }

  /// What the CRs have posted, kept on the phone.
  ///
  /// Cached rather than fetched on demand because the moment a student most
  /// wants to check a deadline is while sitting in a lecture theatre with no
  /// signal. The server is the truth; this is so the app is useful without it.
  static Future<void> _createClassSpaceTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS class_announcements (
        id TEXT PRIMARY KEY,
        section_id TEXT NOT NULL,
        author_name TEXT,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT,
        subject TEXT,
        due_at TEXT,
        created_at TEXT NOT NULL,
        edited_at TEXT,
        edited_by TEXT,
        urgent INTEGER NOT NULL DEFAULT 0,
        flagged INTEGER NOT NULL DEFAULT 0,
        seen INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ann_created '
      'ON class_announcements (section_id, created_at DESC)',
    );
  }

  /// What the class groups say, and which subject each group belongs to.
  ///
  /// A message is kept exactly as it arrived — who wrote it, when, and the
  /// text itself — so anything the AI later files out of it can be traced
  /// back to the message that said it, the way a lecture's lines carry the
  /// minute they were said.
  /// The WhatsApp groups tables.
  ///
  /// Only reachable now from the version-4 step, which a phone upgrading from
  /// v3 still passes through on its way to the version-12 step that drops
  /// them again. A migration that has shipped cannot be edited, so it creates
  /// them and then they go.
  static Future<void> _createGroupTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS class_groups (
        chat_id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        subject_id TEXT,
        watching INTEGER NOT NULL DEFAULT 0,
        is_group INTEGER NOT NULL DEFAULT 1,
        last_seen_at TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS group_messages (
        id TEXT PRIMARY KEY,
        chat_id TEXT NOT NULL,
        subject_id TEXT,
        sender TEXT NOT NULL DEFAULT '',
        body TEXT NOT NULL,
        posted_at TEXT NOT NULL,
        looks_important INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'new',
        filed_into TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_chat ON group_messages(chat_id, posted_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_messages_status ON group_messages(status)',
    );
  }

  /// One weekly class: a subject on a weekday between two times.
  ///
  /// Times are minutes after midnight, local time. `weekday` follows
  /// [DateTime.weekday] (1 = Monday).
  static Future<void> _createTimetable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS timetable_slots (
        id TEXT PRIMARY KEY,
        subject_id TEXT NOT NULL,
        weekday INTEGER NOT NULL,
        start_minute INTEGER NOT NULL,
        end_minute INTEGER NOT NULL,
        room TEXT,
        is_lab INTEGER NOT NULL DEFAULT 0,
        remind INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_timetable_day ON timetable_slots(weekday, start_minute)',
    );
  }

  static Future<void> _onCreate(Database db, int version) async {
    // Subjects a lecture can be filed under. A lab is its own subject, with
    // `lab_of` pointing at its theory course.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS subjects (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color TEXT NOT NULL DEFAULT '#6366F1',
        lab_of TEXT,
        teacher TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        class_subject_id TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS recordings (
        id TEXT PRIMARY KEY,
        subject_id TEXT NOT NULL,
        title TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'recording',
        audio_format TEXT NOT NULL DEFAULT 'aac',
        chunk_duration_min INTEGER NOT NULL DEFAULT 15,
        total_duration_ms INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        notes_markdown TEXT,
        transcript_markdown TEXT,
        notes_updated_at TEXT,
        studied_at TEXT,
        from_note_id TEXT,
        from_author TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS audio_chunks (
        id TEXT PRIMARY KEY,
        recording_id TEXT NOT NULL,
        sequence_number INTEGER NOT NULL,
        file_path TEXT NOT NULL,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'recorded',
        created_at TEXT NOT NULL,
        FOREIGN KEY (recording_id) REFERENCES recordings(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS photos (
        id TEXT PRIMARY KEY,
        recording_id TEXT NOT NULL,
        chunk_index INTEGER NOT NULL,
        file_path TEXT NOT NULL,
        timestamp_ms INTEGER NOT NULL,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        FOREIGN KEY (recording_id) REFERENCES recordings(id) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_chunks_recording ON audio_chunks(recording_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_photos_recording ON photos(recording_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_recordings_subject ON recordings(subject_id)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_chunks_unique '
      'ON audio_chunks(recording_id, sequence_number)',
    );

    await _createTimetable(db);
    // _createTimetable is shared with the version-2 step, which a phone on
    // v1 still runs before reaching the version-13 step that adds this
    // column. A migration that has shipped cannot be edited, so a fresh
    // install adds it here instead.
    await _addColumn(db, 'timetable_slots', 'class_subject_id', 'TEXT');
    await _createClassPostsTable(db);
    await _addClassBookkeeping(db);
    await _addSemesters(db);
    await _seedUnsorted(db);
  }

  /// Every install starts with somewhere to put a Quick Record.
  static Future<void> _seedUnsorted(DatabaseExecutor db) async {
    final now = DateTime.now().toIso8601String();
    await db.insert('subjects', {
      'id': unsortedSubjectId,
      'name': 'Unsorted',
      'color': '#64748B',
      'created_at': now,
      'updated_at': now,
    });
  }

  /// Delete every row, keeping the schema and the Unsorted subject.
  static Future<void> clearAll() async {
    final db = await database;
    await db.transaction((txn) async {
      for (final table in [
        'photos',
        'audio_chunks',
        'recordings',
        'timetable_slots',
        'subjects',
        'class_posts',
        'class_gone',
      ]) {
        await txn.delete(table);
      }
      await _seedUnsorted(txn);
    });
  }

  static Future<void> close() async {
    final db = _database;
    if (db != null) {
      await db.close();
      _database = null;
    }
  }
}
