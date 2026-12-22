import '../../../core/utils/local_changes.dart';
import '../../recording/data/local/recording_database.dart';

/// One thing a class representative announced, as this phone has it.
class ClassPost {
  const ClassPost({
    required this.id,
    required this.kind,
    required this.title,
    required this.author,
    required this.createdAt,
    this.body,
    this.dueAt,
    this.subjectId,
    this.subjectName,
    this.subjectColor,
    this.doneAt,
    this.seen = true,
  });

  final String id;

  /// assignment | quiz | slides | cancelled | notice
  final String kind;

  final String title;
  final String? body;
  final DateTime? dueAt;
  final String author;
  final DateTime createdAt;
  final String? subjectId;
  final String? subjectName;
  final String? subjectColor;

  /// When this phone's owner ticked it off. Local and personal: one student
  /// finishing an assignment must not finish it for the other thirty-nine.
  final DateTime? doneAt;

  /// Whether the inbox has been opened since this arrived.
  final bool seen;

  bool get done => doneAt != null;

  /// Something to do, as opposed to something to know.
  ///
  /// An assignment or a quiz earns a place on somebody's list. "Class
  /// cancelled" does not — it is news, and putting it in Tasks would mean
  /// ticking off a thing nobody has to do.
  bool get isWork => kind == 'assignment' || kind == 'quiz';

  /// The one or two words this goes by.
  String get label => switch (kind) {
    'assignment' => 'Assignment',
    'quiz' => 'Quiz',
    'slides' => 'Slides',
    'cancelled' => 'Class cancelled',
    _ => 'Notice',
  };

  static ClassPost fromRow(Map<String, Object?> row) => ClassPost(
    id: row['id'] as String,
    kind: (row['kind'] as String?) ?? 'notice',
    title: (row['title'] as String?) ?? '',
    body: (row['body'] as String?)?.trim(),
    dueAt: DateTime.tryParse(row['due_at'] as String? ?? '')?.toLocal(),
    author: (row['author'] as String?) ?? 'your CR',
    createdAt:
        DateTime.tryParse(row['created_at'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    subjectId: row['subject_id'] as String?,
    subjectName: row['subject_name'] as String?,
    subjectColor: row['color'] as String?,
    doneAt: DateTime.tryParse(row['done_at'] as String? ?? '')?.toLocal(),
    seen: row['seen'] != 0,
  );
}

/// The announcements cache on this phone.
class ClassPostsDao {
  const ClassPostsDao();

  /// Everything the CRs have announced, newest first.
  ///
  /// Joined to the local subject so a task can carry its course's colour,
  /// which is how it looks like the rest of the list rather than an import.
  Future<List<ClassPost>> all() async {
    final db = await RecordingDatabase.database;
    final rows = await db.rawQuery('''
      SELECT p.*, s.color AS color,
             COALESCE(s.name, p.subject_name) AS subject_name
      FROM class_posts p
      LEFT JOIN subjects s ON s.id = p.subject_id
      ORDER BY p.created_at DESC
    ''');
    return [for (final row in rows) ClassPost.fromRow(row)];
  }

  /// Tick one off, or put it back. False when it is not there any more: the
  /// CR took it down while it was on the screen.
  Future<bool> setDone(String id, bool done) async {
    final db = await RecordingDatabase.database;
    final changed = await db.update(
      'class_posts',
      {'done_at': done ? DateTime.now().toIso8601String() : null},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (changed > 0) LocalChanges.bump();
    return changed > 0;
  }

  /// The inbox was opened, so the bell has nothing new to say.
  Future<void> markAllSeen() async {
    final db = await RecordingDatabase.database;
    final changed = await db.update('class_posts', {
      'seen': 1,
    }, where: 'seen = 0');
    if (changed > 0) LocalChanges.bump();
  }
}
