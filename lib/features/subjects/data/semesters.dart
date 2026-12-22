import 'package:sqflite/sqflite.dart';

import '../../../core/utils/local_changes.dart';
import '../../recording/data/local/recording_database.dart';

/// Ending a semester on this phone.
///
/// A class's subjects are filed away when its CR starts the next semester.
/// These are the student's own: subjects they made, for a course with no
/// class on Lecto. "New semester" files them away under a name they choose,
/// so the lists they pick from every day start empty again. Nothing is
/// deleted: every folder, lecture and note stays, under Past semesters.
class Semesters {
  const Semesters._();

  /// What to suggest calling the semester that is ending.
  ///
  /// Fall runs from August into January, Spring from February to July, which
  /// is how most universities in Pakistan count them. Only a suggestion.
  static String suggestName([DateTime? now]) {
    final day = now ?? DateTime.now();
    if (day.month >= 8) return 'Fall ${day.year}';
    if (day.month == 1) return 'Fall ${day.year - 1}';
    return 'Spring ${day.year}';
  }

  /// The subjects "New semester" would file away: this semester's own ones.
  ///
  /// A class subject is left alone. It moves when the class does, and filing
  /// it here would only be undone by the next refresh.
  static Future<List<Map<String, Object?>>> fileable([
    DatabaseExecutor? db,
  ]) async {
    final executor = db ?? await RecordingDatabase.database;
    return executor.query(
      'subjects',
      columns: ['id', 'name'],
      where: 'ended_as IS NULL AND class_subject_id IS NULL AND id <> ?',
      whereArgs: [RecordingDatabase.unsortedSubjectId],
      orderBy: 'name COLLATE NOCASE',
    );
  }

  /// File [fileable] away under [label]. Their classes come off the
  /// timetable, since the semester they met in is over. Returns how many.
  static Future<int> fileAway(String label) async {
    final name = label.trim();
    if (name.isEmpty) throw ArgumentError('A semester needs a name');

    final db = await RecordingDatabase.database;
    final count = await db.transaction((txn) async {
      final ids = [for (final row in await fileable(txn)) row['id'] as String];
      if (ids.isEmpty) return 0;
      final marks = List.filled(ids.length, '?').join(', ');
      await txn.update(
        'subjects',
        {
          'ended_as': name,
          'ended_at': DateTime.now().toIso8601String(),
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id IN ($marks)',
        whereArgs: ids,
      );
      // Only their own classes. A class the class put there belongs to it.
      await txn.delete(
        'timetable_slots',
        where: 'subject_id IN ($marks) AND class_subject_id IS NULL',
        whereArgs: ids,
      );
      return ids.length;
    });
    if (count > 0) LocalChanges.bump();
    return count;
  }

  /// Bring a filed subject back to this semester, with its lab or its
  /// course. Its old classes are not put back on the timetable: they were
  /// last semester's times.
  ///
  /// Only their own subjects. One the class filed away comes back when the
  /// CR brings it back.
  static Future<void> bringBack(String subjectId) async {
    final db = await RecordingDatabase.database;
    final changed = await db.update(
      'subjects',
      {
        'ended_as': null,
        'ended_at': null,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where:
          '(id = ? OR lab_of = ? OR id = (SELECT lab_of FROM subjects '
          'WHERE id = ?)) AND class_subject_id IS NULL AND ended_as IS NOT NULL',
      whereArgs: [subjectId, subjectId, subjectId],
    );
    if (changed > 0) LocalChanges.bump();
  }
}
