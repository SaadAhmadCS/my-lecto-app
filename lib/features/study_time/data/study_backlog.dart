import '../../recording/data/local/recording_database.dart';

/// A lecture that has been recorded but not yet gone over.
class WaitingLecture {
  const WaitingLecture({
    required this.id,
    required this.title,
    required this.subject,
    required this.recordedAt,
    required this.minutes,
    required this.hasNotes,
  });

  final String id;
  final String title;
  final String subject;
  final DateTime recordedAt;
  final int minutes;
  final bool hasNotes;
}

/// What is still waiting to be studied.
///
/// The point of the reminder is not to nag at a time of day; it is to say what
/// has piled up. "Two hours" means nothing — "today's Machine Learning lecture
/// and two from last week" is something a person can act on.
class StudyBacklog {
  const StudyBacklog({required this.today, required this.earlier});

  const StudyBacklog.empty() : today = const [], earlier = const [];

  final List<WaitingLecture> today;
  final List<WaitingLecture> earlier;

  int get total => today.length + earlier.length;

  bool get isEmpty => total == 0;

  /// Minutes of lecture waiting to be gone over.
  int get minutes =>
      [...today, ...earlier].fold(0, (sum, l) => sum + l.minutes);

  /// One line naming what is waiting, newest first.
  ///
  /// Subjects rather than lecture titles: "Machine Learning and Advanced
  /// Database Systems" reads like a plan, while a list of dated titles reads
  /// like a database.
  String get line {
    if (isEmpty) return 'Nothing waiting — you are up to date.';

    final names = <String>[];
    for (final lecture in [...today, ...earlier]) {
      if (!names.contains(lecture.subject)) names.add(lecture.subject);
      if (names.length == 3) break;
    }

    final subjects = switch (names.length) {
      1 => names.first,
      2 => '${names[0]} and ${names[1]}',
      _ => '${names[0]}, ${names[1]} and more',
    };

    if (today.isNotEmpty && earlier.isEmpty) {
      return 'Today: $subjects';
    }
    if (today.isEmpty) {
      return '${earlier.length} still waiting — $subjects';
    }
    return 'Today, plus ${earlier.length} from before — $subjects';
  }

  /// Everything recorded and not yet marked as gone over.
  ///
  /// [now] is the day "today" means; lectures older than [backDays] are left
  /// out, because a reminder about a month-old lecture is noise, not a nudge.
  static Future<StudyBacklog> read({DateTime? now, int backDays = 14}) async {
    final db = await RecordingDatabase.database;
    final today = now ?? DateTime.now();
    final midnight = DateTime(today.year, today.month, today.day);
    final from = midnight.subtract(Duration(days: backDays));

    final rows = await db.rawQuery(
      '''
      SELECT r.id, r.title, r.created_at, r.total_duration_ms,
             r.notes_markdown, s.name AS subject
      FROM recordings r
      LEFT JOIN subjects s ON s.id = r.subject_id
      WHERE r.status != 'recording'
        AND r.studied_at IS NULL
        AND r.created_at >= ?
      ORDER BY r.created_at DESC
      ''',
      [from.toIso8601String()],
    );

    final todayList = <WaitingLecture>[];
    final earlier = <WaitingLecture>[];

    for (final row in rows) {
      final at =
          DateTime.tryParse(row['created_at'] as String? ?? '') ?? midnight;
      final lecture = WaitingLecture(
        id: row['id'] as String,
        title: row['title'] as String? ?? 'Lecture',
        subject: (row['subject'] as String? ?? 'Unsorted'),
        recordedAt: at,
        minutes: ((row['total_duration_ms'] as int? ?? 0) / 60000).round(),
        hasNotes: ((row['notes_markdown'] as String?) ?? '').trim().isNotEmpty,
      );
      (at.isBefore(midnight) ? earlier : todayList).add(lecture);
    }

    return StudyBacklog(today: todayList, earlier: earlier);
  }

  /// Mark a lecture as gone over — or put it back if it was ticked by mistake.
  static Future<void> setStudied(String id, bool studied) async {
    final db = await RecordingDatabase.database;
    await db.update(
      'recordings',
      {'studied_at': studied ? DateTime.now().toIso8601String() : null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<bool> isStudied(String id) async {
    final db = await RecordingDatabase.database;
    final rows = await db.query(
      'recordings',
      columns: ['studied_at'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty && rows.first['studied_at'] != null;
  }
}
