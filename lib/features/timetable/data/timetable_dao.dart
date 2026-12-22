import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../recording/data/local/recording_database.dart';
import '../../subjects/data/lab_subjects.dart';
import '../services/timetable_import.dart';
import 'class_slot.dart';

/// The weekly timetable, stored on the device.
///
/// Two kinds of class live in it. The student's own, which they can change and
/// delete, and the ones their class provides, which follow the CR. Taking one
/// of those off the timetable hides it: a deleted row would only be filled in
/// again the next time the class is read.
class TimetableDao {
  static const _uuid = Uuid();

  static const _select = '''
    SELECT t.*, s.name AS subject_name, s.color AS subject_color
    FROM timetable_slots t
    JOIN subjects s ON s.id = t.subject_id
  ''';

  /// Every class, Monday first, in time order within a day.
  Future<List<ClassSlot>> list() async {
    final db = await RecordingDatabase.database;
    final rows = await db.rawQuery(
      '$_select WHERE t.hidden = 0 ORDER BY t.weekday, t.start_minute',
    );
    return rows.map(ClassSlot.fromRow).toList();
  }

  Future<ClassSlot?> get(String id) async {
    final db = await RecordingDatabase.database;
    final rows = await db.rawQuery('$_select WHERE t.id = ? AND t.hidden = 0', [
      id,
    ]);
    return rows.isEmpty ? null : ClassSlot.fromRow(rows.first);
  }

  /// Classes the class provides that they took off their own timetable.
  Future<List<ClassSlot>> hidden() async {
    final db = await RecordingDatabase.database;
    final rows = await db.rawQuery(
      '$_select WHERE t.hidden = 1 ORDER BY t.weekday, t.start_minute',
    );
    return rows.map(ClassSlot.fromRow).toList();
  }

  /// Put a hidden class back.
  Future<void> unhide(String id) async {
    final db = await RecordingDatabase.database;
    await db.update(
      'timetable_slots',
      {'hidden': 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// The class on right now (or about to start), if any.
  ///
  /// When classes overlap, the one that started most recently wins.
  Future<ClassSlot?> activeAt(DateTime now) async {
    final slots = (await list()).where((slot) => slot.isOnAt(now)).toList()
      ..sort((a, b) => b.startMinute.compareTo(a.startMinute));
    return slots.isEmpty ? null : slots.first;
  }

  /// Add the same class on each of [weekdays].
  ///
  /// A lab goes into the course's lab folder, whichever half was picked.
  Future<void> add({
    required String subjectId,
    required Iterable<int> weekdays,
    required int startMinute,
    required int endMinute,
    String? room,
    bool isLab = false,
    bool remind = true,
  }) async {
    final db = await RecordingDatabase.database;
    final now = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      final subject = await LabSubjects.subjectForClass(
        txn,
        subjectId,
        isLab: isLab,
      );
      for (final weekday in weekdays) {
        await _put(txn, {
          'subject_id': subject,
          'weekday': weekday,
          'start_minute': startMinute,
          'end_minute': endMinute,
          'room': _clean(room),
          'is_lab': isLab ? 1 : 0,
          'remind': remind ? 1 : 0,
          'created_at': now,
        });
      }
    });
  }

  /// Add one class, unless it is already there.
  ///
  /// The same subject at the same hour of the same day is the same class.
  /// Twice on the timetable it is two reminders for one lecture. One the class
  /// provides keeps the class's room and times, and comes back if it was
  /// hidden: they have just said they go to it.
  static Future<void> _put(
    DatabaseExecutor db,
    Map<String, Object?> slot,
  ) async {
    final same = await db.query(
      'timetable_slots',
      columns: ['id', 'class_subject_id'],
      where: 'subject_id = ? AND weekday = ? AND start_minute = ?',
      whereArgs: [slot['subject_id'], slot['weekday'], slot['start_minute']],
      limit: 1,
    );
    if (same.isEmpty) {
      await db.insert('timetable_slots', {'id': _uuid.v4(), ...slot});
      return;
    }
    await db.update(
      'timetable_slots',
      {
        'hidden': 0,
        'remind': slot['remind'],
        if (same.first['class_subject_id'] == null) ...{
          'end_minute': slot['end_minute'],
          'room': slot['room'],
        },
      },
      where: 'id = ?',
      whereArgs: [same.first['id']],
    );
  }

  Future<void> update({
    required String id,
    required String subjectId,
    required int weekday,
    required int startMinute,
    required int endMinute,
    String? room,
    required bool isLab,
    required bool remind,
  }) async {
    final db = await RecordingDatabase.database;
    final subject = await LabSubjects.subjectForClass(
      db,
      subjectId,
      isLab: isLab,
    );
    await db.update(
      'timetable_slots',
      {
        'subject_id': subject,
        'weekday': weekday,
        'start_minute': startMinute,
        'end_minute': endMinute,
        'room': _clean(room),
        'is_lab': isLab ? 1 : 0,
        'remind': remind ? 1 : 0,
      },
      // Never one the class provides: the next sync would put it back, and
      // until then the phone would be wrong about where the lecture is.
      where: 'id = ? AND class_subject_id IS NULL',
      whereArgs: [id],
    );
  }

  Future<void> setRemind(String id, bool remind) async {
    final db = await RecordingDatabase.database;
    await db.update(
      'timetable_slots',
      {'remind': remind ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Take a class off the timetable.
  Future<void> delete(String id) async {
    final db = await RecordingDatabase.database;
    await db.transaction((txn) async {
      final own = await txn.delete(
        'timetable_slots',
        where: 'id = ? AND class_subject_id IS NULL',
        whereArgs: [id],
      );
      if (own > 0) return;
      await txn.update(
        'timetable_slots',
        {'hidden': 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  /// Save a whole imported timetable at once.
  ///
  /// Each class goes into the subject it names — matched the way people
  /// abbreviate (see [TimetableImport.sameCourse]), so "Intro to Computer
  /// Arch" finds "Introduction to Computer Architecture" — and missing
  /// subjects are created, coloured from [palette] with colours already in
  /// use skipped first. With [replace], the classes they put in themselves are
  /// cleared first; the ones their class provides stay. All or nothing.
  ///
  /// Returns how many subjects were created.
  Future<int> importClasses(
    List<ImportedClass> classes, {
    required bool replace,
    required List<String> palette,
  }) async {
    final db = await RecordingDatabase.database;
    final now = DateTime.now().toIso8601String();

    return db.transaction((txn) async {
      final subjects = await txn.query(
        'subjects',
        columns: ['id', 'name', 'color'],
      );
      // (name, id) of every subject, growing as new ones are created.
      final known = [
        for (final s in subjects) (s['name'] as String, s['id'] as String),
      ];
      final used = subjects
          .map((s) => (s['color'] as String).toLowerCase())
          .toSet();
      final colors = [
        ...palette.where((c) => !used.contains(c.toLowerCase())),
        ...palette,
      ];

      if (replace) {
        await txn.delete('timetable_slots', where: 'class_subject_id IS NULL');
      }

      var created = 0;
      for (final c in classes) {
        // "Computer Architecture Lab" is the lab of "Computer Architecture".
        final isLab = c.isLab || LabSubjects.soundsLikeLab(c.subject);
        final name = isLab ? LabSubjects.withoutLab(c.subject) : c.subject;
        var subjectId = _match(known, name);
        if (subjectId == null) {
          subjectId = _uuid.v4();
          await txn.insert('subjects', {
            'id': subjectId,
            'name': name,
            'color': colors[created % colors.length],
            'created_at': now,
            'updated_at': now,
          });
          known.add((name, subjectId));
          created++;
        }
        final filedUnder = await LabSubjects.subjectForClass(
          txn,
          subjectId,
          isLab: isLab,
        );

        await _put(txn, {
          'subject_id': filedUnder,
          'weekday': c.weekday,
          'start_minute': c.startMinute,
          'end_minute': c.endMinute,
          'room': _clean(c.room),
          'is_lab': isLab ? 1 : 0,
          'remind': 1,
          'created_at': now,
        });
      }
      return created;
    });
  }

  static String? _match(List<(String, String)> known, String name) {
    // Spelled the same first: "Computer Programming" is close enough to a good
    // many names, and one of them may simply be it.
    final exactly = name.trim().toLowerCase();
    for (final (existing, id) in known) {
      if (existing.trim().toLowerCase() == exactly) return id;
    }
    for (final (existing, id) in known) {
      if (TimetableImport.sameCourse(existing, name)) return id;
    }
    return null;
  }

  static String? _clean(String? room) {
    final trimmed = room?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }
}
