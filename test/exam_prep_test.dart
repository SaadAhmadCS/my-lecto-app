import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/services/ai_share_service.dart';
import 'package:my_lecto/core/services/notes_parser.dart';
import 'package:my_lecto/features/exam_prep/exam_prep_service.dart';

void main() {
  group('exam hints in notes', () {
    test('an Exam Hints section is read as hints, not quizzes', () {
      final notes = NotesParser.parse('''
## Quizzes & Exams
- 2026-09-29 — Quiz 2 — eigenvalues, 20 minutes
## Exam Hints
- "Diagonalisation will definitely come in the final."
- Students always forget to check that eigenvectors are non-zero.
''');
      expect(notes.quizzes, hasLength(1));
      expect(notes.examHints, [
        '"Diagonalisation will definitely come in the final."',
        'Students always forget to check that eigenvectors are non-zero.',
      ]);
    });

    test('recognises other names for the section', () {
      for (final heading in [
        'Exam Tips',
        'Common mistakes',
        'Hints for the exam',
        'Things to be careful about',
      ]) {
        final notes = NotesParser.parse('$heading\n- a hint');
        expect(notes.examHints, ['a hint'], reason: heading);
      }
    });

    test('"None" is not a hint', () {
      expect(NotesParser.parse('## Exam Hints\n- None').examHints, isEmpty);
    });

    test('the prompt asks for exam hints', () {
      final prompt = AiShareService.buildPrompt(title: 'Lecture');
      expect(prompt, contains(AiShareService.examHintsHeading));
      expect(prompt, contains('mistakes'));
    });
  });

  group('exam prep', () {
    PrepLecture lecture(
      String id,
      String date,
      String notes, {
      String? transcript,
    }) => PrepLecture(
      id: id,
      title: 'Lecture $id',
      recordedAt: DateTime.parse(date),
      notesMarkdown: notes,
      transcript: transcript,
    );

    final lectures = [
      lecture('1', '2026-09-01', '''
## Summary
Vectors.
## Quizzes & Exams
- 2026-09-10 — Quiz 1 — vectors
## Exam Hints
- Norms always come in quiz 1.
'''),
      lecture('2', '2026-09-15', '''
## Summary
Eigenvalues.
## Quizzes & Exams
- 2026-09-29 — Quiz 2 — eigenvalues
- Final exam — everything
## Exam Hints
- He likes "show that" questions.
## Transcript
Today we look at eigenvalues and eigenvectors in some depth, carefully.
''', transcript: null),
      lecture('3', '2026-09-20', ''),
    ];

    test('announced exams: upcoming first, then undated, then past', () {
      final exams = ExamPrepService.announcedExams(
        lectures,
        now: DateTime(2026, 9, 22),
      );
      expect(exams.map((e) => e.title), ['Quiz 2', 'Final exam', 'Quiz 1']);
    });

    test('the quiz before Quiz 2 is Quiz 1', () {
      final exams = ExamPrepService.announcedExams(
        lectures,
        now: DateTime(2026, 9, 22),
      );
      expect(ExamPrepService.previousExam(exams, exams.first)?.title, 'Quiz 1');
    });

    test('the pack puts every hint first, with where it came from', () {
      final pack = ExamPrepService.buildPack(
        course: 'Linear Algebra',
        exam: PrepExam(title: 'Quiz 2', date: DateTime(2026, 9, 29)),
        lectures: lectures.take(2).toList(),
        includeTranscripts: true,
        teacher: 'Dr. Khan',
      );
      final hints = pack.indexOf('Everything the teacher said about exams');
      final firstLecture = pack.indexOf('# Lecture 1');
      expect(hints, greaterThan(-1));
      expect(hints, lessThan(firstLecture));
      expect(pack, contains('- Norms always come in quiz 1. (2026-09-01'));
      expect(pack, contains('Teacher: Dr. Khan'));
      expect(pack, contains('Exam: Quiz 2 on 2026-09-29'));
      // The transcript inside the notes is moved under its own heading.
      expect(pack, contains("Transcript — the teacher's own words"));
    });

    test('transcripts are left out when asked', () {
      final pack = ExamPrepService.buildPack(
        course: 'Linear Algebra',
        exam: const PrepExam(title: 'Midterm'),
        lectures: lectures.take(2).toList(),
        includeTranscripts: false,
      );
      expect(pack, isNot(contains('in some depth')));
      expect(pack, contains('Eigenvalues.'));
    });

    test('a lecture without notes is not counted as having them', () {
      expect(lectures[2].hasNotes, isFalse);
      expect(lectures[1].examHintCount, 1);
    });

    test('the prompt never claims transcripts the pack does not carry', () {
      // Every lecture recorded since the study guide replaced the transcript
      // has none. Telling the AI it has "the teacher's own words" over a file
      // without any is an invitation to invent some.
      final withoutTranscripts = [
        PrepLecture(
          id: 'x',
          title: 'Week 1',
          recordedAt: DateTime(2026, 9, 1),
          notesMarkdown: '## Summary\nEigenvalues.\n',
        ),
      ];

      expect(
        ExamPrepService.packHasTranscripts(
          withoutTranscripts,
          includeTranscripts: true,
        ),
        isFalse,
        reason: 'asking for transcripts is not the same as having them',
      );

      final prompt = ExamPrepService.buildPrompt(
        course: 'Linear Algebra',
        exam: const PrepExam(title: 'Quiz'),
        lectureCount: 1,
        includeTranscripts: ExamPrepService.packHasTranscripts(
          withoutTranscripts,
          includeTranscripts: true,
        ),
      );
      expect(prompt, isNot(contains('transcripts')));
      expect(prompt, isNot(contains('actually said')));
    });

    test('the prompt does say so when transcripts are there', () {
      expect(
        ExamPrepService.packHasTranscripts(
          lectures.take(2).toList(),
          includeTranscripts: true,
        ),
        isTrue,
      );
      expect(
        ExamPrepService.packHasTranscripts(
          lectures.take(2).toList(),
          includeTranscripts: false,
        ),
        isFalse,
      );
    });

    test('what a CR posted goes in, labelled and attributed', () {
      // This used to come out of the course's WhatsApp group. The CR typing
      // it into the app is the same person saying the same thing, except it
      // arrives with a kind and a due date, so the pack can call it a viva
      // rather than quoting a line of chat.
      final pack = ExamPrepService.buildPack(
        course: 'Advanced Database Systems',
        exam: const PrepExam(title: 'Quiz'),
        lectures: lectures.take(1).toList(),
        includeTranscripts: false,
        posted: [
          PostedNote(
            author: 'Athar Mustafa Hussain',
            kind: 'assignment',
            title: 'Assignment 3',
            body: 'Viva as well, and bring a print',
            postedAt: DateTime(2026, 9, 29, 20, 20),
            dueAt: DateTime(2026, 10, 6),
          ),
        ],
      );
      expect(pack, contains('Posted to the class'));
      expect(pack, contains('Assignment:'));
      expect(pack, contains('Assignment 3'));
      expect(pack, contains('Viva as well'));
      expect(pack, contains('Athar Mustafa Hussain'));
      expect(pack, contains('2026-09-29'));
      expect(
        pack,
        contains('due 2026-10-06'),
        reason: 'a deadline is the point',
      );

      final prompt = ExamPrepService.buildPrompt(
        course: 'Advanced Database Systems',
        exam: const PrepExam(title: 'Quiz'),
        lectureCount: 1,
        includeTranscripts: false,
        postedCount: 1,
      );
      expect(prompt, contains('1 thing the class representative announced'));
    });

    test('a lecture whose headings were stripped gets them back', () {
      // Gemini and Claude drop markdown when a reply is copied out, so the
      // notes arrive flat. Sent on to an AI, a wall of text is far harder to
      // keep straight than marked sections.
      final flat = PrepLecture(
        id: 'flat',
        title: 'Week 3',
        recordedAt: DateTime(2026, 9, 15),
        notesMarkdown:
            'Summary\nReplica sets and sharding.\n\n'
            'Exam Hints\n- Aggregation will be on the paper.\n\n'
            'Key Concepts\n- Arbiter — casts the deciding vote.\n',
      );
      final pack = ExamPrepService.buildPack(
        course: 'Advanced Database Systems',
        exam: const PrepExam(title: 'Quiz'),
        lectures: [flat],
        includeTranscripts: false,
      );
      expect(pack, contains('## Summary'));
      expect(pack, contains('## Exam Hints'));
      expect(pack, contains('## Key Concepts'));
      expect(pack, contains('Replica sets and sharding.'));
    });

    test('the prompt names the exam, the teacher and the tasks', () {
      final prompt = ExamPrepService.buildPrompt(
        course: 'Linear Algebra',
        exam: PrepExam(title: 'Quiz 2', date: DateTime(2026, 9, 29)),
        lectureCount: 2,
        includeTranscripts: true,
        teacher: 'Dr. Khan',
      );
      expect(prompt, contains('Quiz 2 on 2026-09-29'));
      expect(prompt, contains('Dr. Khan'));
      expect(prompt, contains('Practice paper'));
      expect(prompt, contains('Traps'));
    });
  });
}
