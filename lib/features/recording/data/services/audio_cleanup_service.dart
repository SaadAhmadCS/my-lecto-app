import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../local/recording_database.dart';

/// A lecture whose audio is still taking up room.
class FreeableLecture {
  const FreeableLecture({
    required this.id,
    required this.title,
    required this.recordedAt,
    required this.bytes,
    required this.subjectName,
    required this.hasNotes,
  });

  final String id;
  final String title;
  final DateTime recordedAt;
  final int bytes;
  final String? subjectName;

  /// Whether the notes have already been made from it.
  ///
  /// The whole safety of this feature rests here: audio with notes has done
  /// its job, and audio without them has not.
  final bool hasNotes;

  int get daysOld => DateTime.now().difference(recordedAt).inDays;
}

/// Freeing up the space the recordings take, without losing the lectures.
///
/// A term of audio is several gigabytes, and on a phone that is the difference
/// between recording tomorrow's lecture and not. But once the notes are made,
/// the audio has done its work: the notes, the transcript, the tasks, the
/// quizzes and the photos are what the student actually goes back to.
///
/// So this deletes the audio files and nothing else. The lecture stays in its
/// subject, opens the same way, and keeps everything that was read out of it.
/// What is lost is the ability to play it back or send it to an AI again,
/// which is why audio with no notes yet is never offered.
class AudioCleanupService {
  const AudioCleanupService();

  /// Lectures whose audio could go, newest first.
  ///
  /// Only ones whose notes already exist. A recording still waiting to be
  /// turned into notes is the one thing here that cannot be replaced.
  Future<List<FreeableLecture>> freeable() async {
    final db = await RecordingDatabase.database;
    final rows = await db.rawQuery('''
      SELECT r.id, r.title, r.created_at, s.name AS subject_name,
             COALESCE(SUM(c.size_bytes), 0) AS bytes,
             COUNT(c.id) AS chunks,
             CASE WHEN r.notes_markdown IS NOT NULL
                   AND TRIM(r.notes_markdown) <> '' THEN 1 ELSE 0 END AS has_notes
      FROM recordings r
      LEFT JOIN audio_chunks c ON c.recording_id = r.id
      LEFT JOIN subjects s ON s.id = r.subject_id
      GROUP BY r.id
      HAVING chunks > 0
      ORDER BY r.created_at DESC
    ''');

    return [
      for (final row in rows)
        if ((row['has_notes'] as int? ?? 0) == 1)
          FreeableLecture(
            id: row['id'] as String,
            title: (row['title'] as String?) ?? 'Lecture',
            recordedAt:
                DateTime.tryParse(row['created_at'] as String? ?? '') ??
                DateTime.now(),
            bytes: (row['bytes'] as int?) ?? 0,
            subjectName: row['subject_name'] as String?,
            hasNotes: true,
          ),
    ];
  }

  /// How much audio is held by lectures that still have no notes.
  ///
  /// Shown separately rather than hidden, so nobody wonders why the numbers
  /// do not add up to what Android reports.
  Future<({int bytes, int lectures})> stillNeeded() async {
    final db = await RecordingDatabase.database;
    final rows = await db.rawQuery('''
      SELECT COALESCE(SUM(c.size_bytes), 0) AS bytes,
             COUNT(DISTINCT r.id) AS lectures
      FROM recordings r
      JOIN audio_chunks c ON c.recording_id = r.id
      WHERE r.notes_markdown IS NULL OR TRIM(r.notes_markdown) = ''
    ''');
    final row = rows.first;
    return (
      bytes: (row['bytes'] as int?) ?? 0,
      lectures: (row['lectures'] as int?) ?? 0,
    );
  }

  /// Delete the audio of one lecture, keeping the lecture itself.
  ///
  /// Returns how many bytes went. The files go first: a row removed before
  /// its file would leave audio on the phone that nothing knows about and
  /// nothing can ever delete.
  Future<int> free(String recordingId) async {
    final db = await RecordingDatabase.database;
    final chunks = await db.query(
      'audio_chunks',
      columns: ['file_path', 'size_bytes'],
      where: 'recording_id = ?',
      whereArgs: [recordingId],
    );

    var freed = 0;
    for (final chunk in chunks) {
      final path = chunk['file_path'] as String?;
      final recorded = (chunk['size_bytes'] as int?) ?? 0;
      if (path == null) continue;
      try {
        final file = File(path);
        if (await file.exists()) {
          freed += await file.length();
          await file.delete();
        } else {
          // Already gone — Android cleared it, or a restore brought the rows
          // back without the files. The row still has to go, and the size it
          // recorded is the honest thing to report: saying "0 bytes freed"
          // while removing a gigabyte of rows is worse than an estimate.
          freed += recorded;
        }
      } catch (e) {
        // A file that will not delete is worth carrying on past: the rest of
        // the lecture's audio should still go.
        debugPrint('AudioCleanup: could not delete $path ($e)');
      }
    }

    // Any audio the list did not know about, such as a copy half made when
    // the app was closed. The photos of the board stay: they are part of the
    // notes, and small. The folder goes only once nothing is left in it.
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/recordings/$recordingId');
      if (await dir.exists()) {
        for (final file in (await dir.list().toList()).whereType<File>()) {
          final name = file.uri.pathSegments.last;
          if (!name.startsWith('chunk_')) continue;
          freed += await file.length();
          await file.delete();
        }
        if (await dir.list().isEmpty) await dir.delete();
      }
    } catch (e) {
      debugPrint('AudioCleanup: could not tidy the folder ($e)');
    }

    await db.delete(
      'audio_chunks',
      where: 'recording_id = ?',
      whereArgs: [recordingId],
    );
    return freed;
  }

  /// Free everything older than [days], keeping anything more recent.
  ///
  /// The default is a fortnight: long enough that this week's and last week's
  /// lectures are still there to re-send to an AI if the notes came back
  /// wrong, which is the one reason somebody wants the audio after the notes
  /// exist.
  Future<({int bytes, int lectures})> freeOlderThan({int days = 14}) async {
    final old = (await freeable()).where((l) => l.daysOld >= days).toList();
    var freed = 0;
    for (final lecture in old) {
      freed += await free(lecture.id);
    }
    return (bytes: freed, lectures: old.length);
  }

  /// "1.2 GB", "430 MB" — a size as somebody would say it.
  static String size(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).round()} MB';
    if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
    return '$bytes bytes';
  }
}
