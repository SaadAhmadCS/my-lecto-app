import 'dart:convert';

import '../../recording/data/local/recording_database.dart';

/// Everything of yours worth reading on a laptop, gathered into one object.
///
/// What is in it: your subjects, including the ones you added yourself that
/// no class knows about; your weekly timetable; and every lecture that has
/// notes, with those notes exactly as your AI wrote them.
///
/// What is not in it, and why:
///
///   * Audio. A term of it is gigabytes, it will not fit through this, and
///     there is nothing to do with it on a laptop that the phone cannot
///     already do.
///   * Transcripts. They are long, and they are the one part of a lecture
///     that reads like a recording of a room.
///   * Photos. They live as files on the phone; sending them means sending
///     the files, which is a different job.
///   * Lectures with no notes yet. There is nothing in them to study.
///
/// Lectures that arrived from your class are included but flagged, so the
/// website can show them once rather than twice when somebody is reading
/// their own notes and their class's side by side.
class HandoffBundle {
  const HandoffBundle._();

  /// The format the website knows how to read.
  static const version = 1;

  /// Build it, newest lecture first.
  static Future<Map<String, dynamic>> build({String? deviceName}) async {
    final db = await RecordingDatabase.database;

    final subjects = await db.query('subjects', orderBy: 'name COLLATE NOCASE');
    final slots = await db.query('timetable_slots');
    final lectures = await db.rawQuery('''
      SELECT id, subject_id, title, created_at, notes_markdown,
             total_duration_ms, studied_at, from_author, notes_updated_at
      FROM recordings
      WHERE notes_markdown IS NOT NULL AND TRIM(notes_markdown) <> ''
      ORDER BY created_at DESC
    ''');

    return {
      'v': version,
      'madeAt': DateTime.now().toIso8601String(),
      if (deviceName != null) 'device': deviceName,

      'subjects': [
        for (final s in subjects)
          {
            'id': s['id'],
            'name': s['name'],
            'color': s['color'],
            'teacher': s['teacher'],
            // A lab belongs to another subject rather than standing alone.
            'labOf': s['lab_of'],
            // Set when the subject came from a class, so the website can tell
            // a shared subject from one somebody added for themselves.
            'fromClass': s['class_subject_id'] != null,
            // The semester it was filed away with, once that one is over.
            'endedAs': s['ended_as'],
          },
      ],

      'slots': [
        for (final t in slots)
          {
            'subjectId': t['subject_id'],
            'weekday': t['weekday'],
            'start': t['start_minute'],
            'end': t['end_minute'],
            'room': t['room'],
            'isLab': (t['is_lab'] as int? ?? 0) == 1,
          },
      ],

      'lectures': [
        for (final r in lectures)
          {
            'id': r['id'],
            'subjectId': r['subject_id'],
            'title': r['title'],
            'at': r['created_at'],
            'notes': r['notes_markdown'],
            'minutes': _minutes(r['total_duration_ms']),
            'studied': r['studied_at'] != null,
            'notesAt': r['notes_updated_at'],
            // Whoever shared it, when it came from the class rather than
            // from this phone's own recording.
            'sharedBy': r['from_author'],
          },
      ],
    };
  }

  static int? _minutes(Object? ms) {
    final value = ms is int ? ms : int.tryParse('${ms ?? ''}');
    if (value == null || value <= 0) return null;
    return (value / 60000).round();
  }

  /// What actually gets encrypted.
  static Future<String> json({String? deviceName}) async =>
      jsonEncode(await build(deviceName: deviceName));

  /// A plain-words summary for the screen that is about to send it, so
  /// nobody is asked to hand something over without being told what.
  static ({int lectures, int subjects, int slots, int bytes}) describe(
    Map<String, dynamic> bundle,
  ) {
    final body = jsonEncode(bundle);
    return (
      lectures: (bundle['lectures'] as List).length,
      subjects: (bundle['subjects'] as List).length,
      slots: (bundle['slots'] as List).length,
      bytes: utf8.encode(body).length,
    );
  }

  /// "420 KB", "1.8 MB" — the size as somebody would say it.
  static String size(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
    return '$bytes bytes';
  }
}
