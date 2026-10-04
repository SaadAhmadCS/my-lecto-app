import 'package:flutter/foundation.dart';

import '../../subjects/data/subject_matcher.dart';
import 'class_models.dart';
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
    this.notesMarkdown,
    this.minutes,
    this.thanks = 0,
  });

  final String id;
  final String subjectId;
  final DateTime lectureDate;
  final String author;
  final String title;
  final bool authorIsMe;

  /// Null when only the fact of it was fetched, not the notes themselves.
  final String? notesMarkdown;
  final int? minutes;
  final int thanks;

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
      notesMarkdown: json['notes_markdown'] as String?,
      minutes: (json['minutes'] as num?)?.toInt(),
      thanks: (json['thanks'] as num?)?.toInt() ?? 0,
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

  /// Which enrolled subject a local subject name belongs to, if any.
  ///
  /// Matched by name because the lecture was filed under a folder on this
  /// phone, which the class server has never heard of. "Advance Database" and
  /// "Advanced Database Systems" are the same course to a student and two
  /// strings to a computer, which is what the matcher is for.
  EnrolledSubject? subjectFor(String? localName) {
    final name = localName?.trim();
    if (name == null || name.isEmpty) return null;
    final mine = EnrolmentStore.approved;
    if (mine.isEmpty) return null;

    for (final s in mine) {
      if (s.name.toLowerCase() == name.toLowerCase()) return s;
    }
    final guess = SubjectMatcher.guess(name, [
      for (final s in mine) {'id': s.subjectId, 'name': s.name},
    ]);
    if (guess == null) return null;
    for (final s in mine) {
      if (s.subjectId == guess) return s;
    }
    return null;
  }

  /// Whether somebody has already published this lecture.
  ///
  /// Asked *before* a recorder starts the work, not after. The point of the
  /// whole arrangement is that the second person to have the idea is told
  /// "Ahmed did Wednesday already" rather than spending an evening on it and
  /// finding out at the end.
  Future<PostedLecture?> alreadyPosted({
    required String subjectId,
    required DateTime lectureDate,
  }) async {
    final me = await ClassServer.signIn();
    final client = ClassServer.client;
    if (client == null) return null;
    try {
      final rows = await client
          .from('lecture_posts')
          .select(
            'id, subject_id, lecture_date, author_id, author_name, '
            'title, minutes, thanks',
          )
          .eq('subject_id', subjectId)
          .eq('lecture_date', _day(lectureDate))
          .limit(1);
      final list = rows as List;
      if (list.isEmpty) return null;
      return PostedLecture.fromJson(
        (list.first as Map).cast<String, dynamic>(),
        me,
      );
    } catch (e) {
      debugPrint('LecturePosts: could not check the lecture ($e)');
      return null;
    }
  }

  /// Publish this lecture to everybody who takes the subject.
  Future<void> publish({
    required String subjectId,
    required DateTime lectureDate,
    required String title,
    required String notesMarkdown,
    bool hasTranscript = false,
    int? minutes,
  }) async {
    final me = await ClassServer.signIn();
    final client = ClassServer.client;
    if (client == null || me == null) {
      throw const ClassError('Could not reach the server. Check your signal.');
    }
    try {
      // A subject can be taught twice in one day -- Linear Algebra at 08:30
      // and again at 13:30 -- and the database used to allow one lecture per
      // subject per date, so whoever recorded the afternoon class was told it
      // had already been posted. The server works out which of the day's
      // classes this is from the timetable and what is already there.
      final sitting = await client.rpc(
        'next_sitting',
        params: {
          'p_subject': subjectId,
          'p_date': _day(lectureDate),
        },
      );

      await client.from('lecture_posts').upsert({
        'subject_id': subjectId,
        'lecture_date': _day(lectureDate),
        'sitting': sitting is int ? sitting : 1,
        'author_id': me,
        'author_name': await ClassServer.myName(),
        'title': title.trim(),
        'notes_markdown': notesMarkdown,
        'has_transcript': hasTranscript,
        if (minutes != null) 'minutes': minutes,
      }, onConflict: 'subject_id,lecture_date,sitting');
    } catch (e) {
      // The one conflict worth a sentence of its own: somebody else got there
      // first, and the row is theirs, so the update is refused. With more than
      // one sitting this now means every class of that day is taken.
      throw const ClassError(
        'Somebody in your class has already posted this lecture.',
      );
    }
  }

  /// Everything published for these subjects that this phone has not seen.
  ///
  /// Notes included: somebody who missed Monday reads them on the bus, which
  /// is exactly where there is no signal.
  Future<List<PostedLecture>> since(
    DateTime? when, {
    required List<String> subjectIds,
  }) async {
    if (subjectIds.isEmpty) return const [];
    final me = await ClassServer.signIn();
    final client = ClassServer.client;
    if (client == null) return const [];
    try {
      var query = client
          .from('lecture_posts')
          .select(
            'id, subject_id, lecture_date, author_id, author_name, '
            'title, notes_markdown, minutes, thanks, created_at',
          )
          .inFilter('subject_id', subjectIds);
      if (when != null) {
        query = query.gt('created_at', when.toUtc().toIso8601String());
      }
      // Oldest first, so lectures are written in the order they happened.
      final rows = await query.order('created_at', ascending: true);
      return [
        for (final raw in (rows as List))
          ?PostedLecture.fromJson((raw as Map).cast<String, dynamic>(), me),
      ];
    } catch (e) {
      debugPrint('LecturePosts: could not fetch lectures ($e)');
      return const [];
    }
  }

  /// Say thank you to whoever published this one, or take it back.
  ///
  /// The only reward on offer for doing the work, so it is one tap and the
  /// count is kept by the database rather than by whoever wants a bigger one.
  Future<void> thank(String postId, {required bool yes}) async {
    final me = await ClassServer.signIn();
    final client = ClassServer.client;
    if (client == null || me == null) return;
    try {
      if (yes) {
        await client.from('lecture_thanks').upsert({
          'post_id': postId,
          'user_id': me,
        });
      } else {
        await client
            .from('lecture_thanks')
            .delete()
            .eq('post_id', postId)
            .eq('user_id', me);
      }
    } catch (e) {
      debugPrint('LecturePosts: could not record the thanks ($e)');
    }
  }

  /// A lecture belongs to a day, not to a moment. Two recorders in the same
  /// room are minutes apart and must land on the same date.
  static String _day(DateTime when) =>
      '${when.year.toString().padLeft(4, '0')}-'
      '${when.month.toString().padLeft(2, '0')}-'
      '${when.day.toString().padLeft(2, '0')}';
}
