import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../core/services/notes_parser.dart';
import '../../subjects/data/subject_matcher.dart';
import 'class_models.dart';
import 'class_populator.dart';
import 'class_server.dart';
import 'enrolment_store.dart';

/// A lecture somebody in the class already published.
class PostedLecture {
  const PostedLecture({
    required this.id,
    required this.subjectId,
    required this.lectureDate,
    required this.author,
    required this.title,
    required this.authorIsMe,
    this.startMinute,
  });

  final String id;
  final String subjectId;
  final DateTime lectureDate;
  final String author;
  final String title;
  final bool authorIsMe;

  /// When in the day it was, for a subject taught twice. Null when whoever
  /// shared it did so before the app said.
  final int? startMinute;

  static PostedLecture? fromJson(Map<String, dynamic> json, String? me) {
    final id = json['id'] as String?;
    final subjectId = json['subject_id'] as String?;
    final date = DateTime.tryParse(json['lecture_date'] as String? ?? '');
    if (id == null || subjectId == null || date == null) return null;
    final authorId = json['author_id'] as String?;
    return PostedLecture(
      id: id,
      subjectId: subjectId,
      lectureDate: date,
      author: (json['author_name'] as String?)?.trim() ?? 'a classmate',
      title: (json['title'] as String?)?.trim() ?? 'Lecture',
      authorIsMe: me != null && authorId == me,
      startMinute: (json['start_minute'] as num?)?.toInt(),
    );
  }
}

/// The lectures the class shares with itself.
///
/// A recorder does exactly what they already did — record, send it to their
/// own AI, paste the answer back — and this is the one extra step: the result
/// goes to the class as well as into their own app. Nobody else has to do
/// anything; their phones fill themselves in.
///
/// Notes only, never audio. A term of recordings is hundreds of megabytes,
/// and passing a teacher's actual voice around is a different question from
/// sharing the notes somebody made from it.
class LecturePostsRepo {
  const LecturePostsRepo();

  /// Which enrolled subject a folder on this phone belongs to, if any.
  ///
  /// By [classSubjectId] when the folder came from the class or was joined to
  /// it. By name otherwise: "Advance Database" and "Advanced Database Systems"
  /// are the same course to a student and two strings to a computer, which is
  /// what the matcher is for.
  EnrolledSubject? subjectFor(String? localName, {String? classSubjectId}) {
    final mine = EnrolmentStore.approved;
    if (classSubjectId != null) {
      return mine.where((s) => s.subjectId == classSubjectId).firstOrNull;
    }
    // By name, only a subject still running: "Machine Learning" this term is
    // not last term's, whose lectures the class has already filed away.
    final running = mine.where((s) => !s.isEnded).toList();
    final name = localName?.trim();
    if (name == null || name.isEmpty || running.isEmpty) return null;

    for (final s in running) {
      if (s.name.toLowerCase() == name.toLowerCase()) return s;
    }
    final guess = SubjectMatcher.guess(name, [
      for (final s in running) {'id': s.subjectId, 'name': s.name},
    ]);
    if (guess == null) return null;
    for (final s in running) {
      if (s.subjectId == guess) return s;
    }
    return null;
  }

  /// What the class already has from this subject on this day, in the order it
  /// was shared.
  ///
  /// Asked *before* a recorder starts the work, not after. The point of the
  /// whole arrangement is that the second person to have the idea is told
  /// "Ahmed did Wednesday already" rather than spending an evening on it and
  /// finding out at the end.
  ///
  /// Throws a [ClassError] when nobody can say. "I could not ask" used to come
  /// back as "nobody has", and then the evening was wasted anyway.
  Future<List<PostedLecture>> postedOn({
    required String subjectId,
    required DateTime day,
  }) => ClassServer.ask((client, me) async {
    // Everything, rather than a list of columns: a class server that has not
    // been updated has no `start_minute`, and naming it would be refused.
    final rows = await client
        .from('lecture_posts')
        .select()
        .eq('subject_id', subjectId)
        .eq('lecture_date', _day(day))
        .order('created_at', ascending: true);
    return [for (final row in rows) ?PostedLecture.fromJson(row, me)];
  });

  /// Which of [posted] is the class recorded at [at], if any.
  ///
  /// With one class that day it is whatever is there. With two, it is the one
  /// that says it was the same class; one that does not say is offered back as
  /// [unsure], because only the student can tell.
  static ({PostedLecture? same, PostedLecture? unsure}) sameClass(
    List<PostedLecture> posted, {
    required List<ClassSlot> slots,
    required DateTime at,
  }) {
    final classes = [
      for (final s in slots)
        if (s.weekday == at.weekday) s,
    ]..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    if (classes.length < 2) {
      // Their own first: that is the one they can change.
      final mine = posted.where((p) => p.authorIsMe).firstOrNull;
      return (same: mine ?? posted.firstOrNull, unsure: null);
    }

    final mine = ClassPopulator.meetingAt(classes, at.hour * 60 + at.minute);
    PostedLecture? unsure;
    for (final p in posted) {
      final start = p.startMinute;
      if (start == null) {
        unsure ??= p;
      } else if (ClassPopulator.meetingAt(classes, start) == mine) {
        return (same: p, unsure: null);
      }
    }
    return (same: null, unsure: unsure);
  }

  /// Give this lecture to everybody who takes the subject.
  ///
  /// [replace] is the one to change rather than add to. The ticks come out of
  /// it: what this student has finished is not news about what the class has.
  Future<void> publish({
    required String subjectId,
    required DateTime recordedAt,
    required String title,
    required String notesMarkdown,
    bool hasTranscript = false,
    int? minutes,
    PostedLecture? replace,
  }) async {
    // Never the transcript. The student was told only the notes go; the
    // teacher's every word does not belong on the server or in forty phones.
    final notes = NotesParser.untickAll(
      NotesParser.withMarkdownHeadings(
        NotesParser.withoutTranscript(notesMarkdown),
      ),
    );
    final name = await ClassServer.myName();

    await ClassServer.ask(
      (client, me) async {
        try {
          await client.rpc(
            'publish_lecture',
            params: {
              'p_subject': subjectId,
              'p_date': _day(recordedAt),
              'p_title': title.trim(),
              'p_notes': notes,
              'p_minutes': minutes,
              'p_has_transcript': hasTranscript,
              'p_start_minute': recordedAt.hour * 60 + recordedAt.minute,
              'p_replace': replace?.id,
            },
          );
          return;
        } on PostgrestException catch (e) {
          // A class server from before this function: the long way round.
          if (e.code != 'PGRST202') rethrow;
        }

        final values = {
          'title': title.trim(),
          'notes_markdown': notes,
          'has_transcript': hasTranscript,
          'minutes': ?minutes,
        };
        if (replace != null) {
          final changed = await client
              .from('lecture_posts')
              .update(values)
              .eq('id', replace.id)
              .select('id');
          if (changed.isEmpty) {
            throw const ClassError(
              'That lecture is not there any more. Share this one as a new '
              'lecture instead.',
            );
          }
          return;
        }
        final sitting = await client.rpc(
          'next_sitting',
          params: {'p_subject': subjectId, 'p_date': _day(recordedAt)},
        );
        await client.from('lecture_posts').insert({
          ...values,
          'subject_id': subjectId,
          'lecture_date': _day(recordedAt),
          'sitting': sitting is int ? sitting : 1,
          'author_id': me,
          'author_name': name,
        });
      },
      taken:
          'Somebody in your class shared this lecture a moment ago. Your class '
          'has it.',
      refused:
          'Your CR has not let you into this subject yet, so you cannot share '
          'to it.',
    );
  }

  /// Take back a lecture this phone shared.
  Future<void> takeBack(PostedLecture post) => ClassServer.ask(
    (client, _) => client.from('lecture_posts').delete().eq('id', post.id),
    refused: 'Only whoever shared it, or a CR, can take it back.',
  );

  /// A lecture belongs to a day, not to a moment. Two recorders in the same
  /// room are minutes apart and must land on the same date.
  static String _day(DateTime when) =>
      '${when.year.toString().padLeft(4, '0')}-'
      '${when.month.toString().padLeft(2, '0')}-'
      '${when.day.toString().padLeft(2, '0')}';
}
