import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/services/notes_parser.dart';

/// The list items that reached the class with their bullets and boxes still
/// attached, and the ways a reply can be shaped that used to lose something.
void main() {
  ParsedNotes read(String body) => NotesParser.parse(body);
  List<String> names(List<NoteTask> list) => [for (final t in list) t.text];

  group('what stands in front of an item is not its name', () {
    // The three seen on the real class: a list pasted into a list.
    test('double bullets and double boxes', () {
      final notes = read('''
## Assignments
* * [x] Assignment 1
* * [x] Lab 4 Tasks
- [ ] [ ] Lab 5
- - Lab 6
''');
      expect(names(notes.assignments), [
        'Assignment 1',
        'Lab 4 Tasks',
        'Lab 5',
        'Lab 6',
      ]);
      expect(
        notes.assignments.every((a) => !a.done),
        isTrue,
        reason: 'a box after two bullets is the sender\'s, not the student\'s',
      );
    });

    test('an empty box is not an assignment, a quiz or a task', () {
      final notes = read('''
## Assignments
- [ ]
* [x]
## Quizzes & Exams
- [ ]
- []
## Tasks
- [ ]
''');
      expect(notes.assignments, isEmpty);
      expect(notes.quizzes, isEmpty);
      expect(notes.tasks, isEmpty);
    });

    test('every way a box gets typed', () {
      final notes = read(r'''
## Tasks
- [ ] one
- [] two
- \[ \] three
☐ four
* ☑ five
1. [ ] six
2) seven
[ ] eight
• nine
- [✓] ten
''');
      expect(names(notes.tasks), [
        'one', 'two', 'three', 'four', 'five', //
        'six', 'seven', 'eight', 'nine', 'ten',
      ]);
      expect(notes.tasks.any((t) => t.done), isFalse);
    });

    test('bold, negative numbers and links are left alone', () {
      final notes = read('''
## Important
- **Bring** a calculator
- -5 marks for a late report
- [the rubric](https://example.com) is on the portal
## Key Concepts
- [] — an empty list in Python
''');
      expect(notes.important, [
        '**Bring** a calculator',
        '-5 marks for a late report',
        '[the rubric](https://example.com) is on the portal',
      ]);
      expect(notes.concepts.single, '[] — an empty list in Python');
    });

    test('ruled lines between sections are not items', () {
      final notes = read('''
## Summary
A lecture.

---
## Important
- Room 504 from Monday

---

## Assignments
- [ ] Essay

***

## Quizzes & Exams
- Quiz 1

---
## Other Dates
- Guest lecture

---
''');
      expect(notes.summary, 'A lecture.');
      expect(notes.important, ['Room 504 from Monday']);
      expect(names(notes.assignments), ['Essay']);
      expect(notes.quizzes.single.title, 'Quiz 1');
      expect(notes.deadlines.single.description, 'Guest lecture');
    });

    test('a hint pasted as a list in a list loses the stray star', () {
      final notes = read('''
## Exam Hints
* * "This will come in the final"
''');
      expect(notes.examHints, ['"This will come in the final"']);
    });
  });

  group('homework is never dropped', () {
    test('a task whose box was stripped is still a task', () {
      final notes = read('''
## Tasks
- Read chapter 4
- [ ] Solve exercise 3
''');
      expect(names(notes.tasks), ['Read chapter 4', 'Solve exercise 3']);
    });

    test('a list with no bullets at all', () {
      final notes = read('''
Tasks
Read chapter 4
Solve exercise 3
''');
      expect(names(notes.tasks), ['Read chapter 4', 'Solve exercise 3']);
    });

    test('a remark under bulleted tasks is not homework', () {
      final notes = read('''
## Tasks
- [ ] Read chapter 4

Let me know if you want this in more detail!
''');
      expect(names(notes.tasks), ['Read chapter 4']);
    });

    test('Windows line endings do not lose the list', () {
      final notes = read(
        '## Tasks\r\n- [ ] Read chapter 4\r\n- [x] Install Postgres\r\n'
        '## Assignments\r\n- [ ] Lab 3 — due 2026-10-01\r\n',
      );
      expect(names(notes.tasks), ['Read chapter 4', 'Install Postgres']);
      expect(notes.tasks.last.done, isTrue);
      expect(notes.assignments.single.due, DateTime(2026, 10));
    });

    test('news that lost its bullet is not read as a heading', () {
      final notes = read('''
Important
Exam next week
Bring your own laptop
Summary
A lecture.
''');
      expect(notes.important, ['Exam next week', 'Bring your own laptop']);
      expect(notes.summary, 'A lecture.');
    });

    test('a quiz with bold words in it is not a heading', () {
      final notes = read('''
## Quizzes & Exams
**Quiz 1** — 2026-10-09 — covers **everything**
''');
      expect(notes.quizzes.single.title, 'Quiz 1');
      expect(notes.quizzes.single.details, 'covers everything');
      expect(notes.quizzes.single.date, DateTime(2026, 10, 9));
    });

    test('assignments written as headings with their details beneath', () {
      final notes = read('''
## Assignments
### Assignment 1: ER diagram
- Due: 2026-10-12
- Submit on the LMS
- 10 marks
**Assignment 2: SQL queries**
- Due 2026-10-20 at 11:59 pm
## Quizzes & Exams
**Midterm exam**
- 2026-11-02
- Chapters 1 to 5
''');
      expect(names(notes.assignments), [
        'Assignment 1: ER diagram',
        'Assignment 2: SQL queries',
      ]);
      expect(notes.assignments.first.due, DateTime(2026, 10, 12));
      expect(notes.assignments.first.details, 'Submit on the LMS · 10 marks');
      expect(notes.assignments.last.due, DateTime(2026, 10, 20));
      expect(notes.assignments.last.details, 'at 11:59 pm');
      expect(notes.quizzes.single.title, 'Midterm exam');
      expect(notes.quizzes.single.date, DateTime(2026, 11, 2));
      expect(notes.quizzes.single.details, 'Chapters 1 to 5');
    });

    test('indented lines belong to the assignment above them', () {
      final notes = read('''
## Assignments
- [ ] Lab report 3 — due 2026-10-12
  - Screenshots of each query
  - Covers everything up to 2026-10-01
- [ ] Essay
''');
      expect(names(notes.assignments), ['Lab report 3', 'Essay']);
      expect(notes.assignments.first.due, DateTime(2026, 10, 12));
      expect(
        notes.assignments.first.details,
        'Screenshots of each query · Covers everything up to 2026-10-01',
      );
    });

    test('two parts of a long lecture, each with its own headings', () {
      final notes = read('''
## Assignments
- [ ] Lab 3
## Quizzes & Exams
- Quiz 1

## Assignments
- [ ] Lab 4
''');
      expect(names(notes.assignments), ['Lab 3', 'Lab 4']);
    });
  });

  group('names, dates and the rest', () {
    test('a date in brackets does not swap the name for the detail', () {
      final notes = read('''
## Assignments
- [ ] Assignment 1 (due 2026-09-28) — upload to the portal
- [ ] 2026-10-05 — Lab 2 — one PDF
- [ ] Essay on 2026-10-09
- [ ] due 2026-10-12
''');
      expect(names(notes.assignments), [
        'Assignment 1',
        'Lab 2',
        'Essay',
        'Assignment',
      ]);
      expect(notes.assignments[0].due, DateTime(2026, 9, 28));
      expect(notes.assignments[0].details, 'upload to the portal');
      expect(notes.assignments[1].due, DateTime(2026, 10, 5));
      expect(notes.assignments[2].due, DateTime(2026, 10, 9));
      expect(notes.assignments[3].due, DateTime(2026, 10, 12));
    });

    test('quizzes keep their title and what they cover', () {
      final notes = read('''
## Quizzes & Exams
- Quiz 2 on 2026-10-12 — covers chapter 5
- **2026-11-02** — Midterm
- 2026-11-10: Viva - bring your laptop
- 2026-12-01 to 2026-12-10 — Finals
''');
      expect(
        [for (final q in notes.quizzes) q.title],
        ['Quiz 2', 'Midterm', 'Viva', 'Finals'],
      );
      expect(notes.quizzes[0].details, 'covers chapter 5');
      expect(notes.quizzes[1].date, DateTime(2026, 11, 2));
      expect(notes.quizzes[2].details, 'bring your laptop');
      expect(notes.quizzes[3].date, DateTime(2026, 12));
    });

    test('the time of day survives', () {
      final notes = read('''
## Assignments
- [ ] Lab 3 — due 2026-10-01 at 11:59 pm — [0:58:40]
- [ ] Lab 4 — due 2026-10-08 (23:59)
''');
      expect(notes.assignments[0].details, 'at 11:59 pm');
      expect(notes.assignments[0].at, const Duration(minutes: 58, seconds: 40));
      expect(notes.assignments[1].at, isNull);
      expect(notes.assignments[1].details, '(23:59)');
    });

    test('a date with nothing after it but the time it was said', () {
      final notes = read('''
## Assignments
- [ ] Lab 3 — due 2026-10-01 — [0:58:40]
''');
      expect(notes.assignments.single.details, isNull);
      expect(
        notes.assignments.single.at,
        const Duration(minutes: 58, seconds: 40),
      );
    });

    test('other dates, whichever end the date is on', () {
      final notes = read('''
## Other Dates
- **2026-10-10** — Guest lecture
- Course feedback closes — 2026-12-20
- None
''');
      expect(notes.deadlines, hasLength(2));
      expect(notes.deadlines.first.date, DateTime(2026, 10, 10));
      expect(notes.deadlines.first.description, 'Guest lecture');
      expect(notes.deadlines.last.date, DateTime(2026, 12, 20));
      expect(notes.deadlines.last.description, 'Course feedback closes');
    });

    test('a stretch of the recording gives its first moment', () {
      expect(NotesParser.splitTime('Quiz soon [1:02:15 – 1:05:00]'), (
        'Quiz soon',
        const Duration(hours: 1, minutes: 2, seconds: 15),
      ));
    });
  });

  group('an empty section', () {
    test('said in a sentence is still empty', () {
      for (final said in [
        'None',
        'None.',
        'N/A',
        'None mentioned in this lecture.',
        'No assignments were given in this lecture.',
        'No quizzes or exams were mentioned.',
        'No homework',
        'No graded work was assigned during this part.',
        'Nothing mentioned',
      ]) {
        expect(
          read('## Assignments\n- $said').assignments,
          isEmpty,
          reason: said,
        );
      }
    });

    test('but a rule that starts with "no" is kept', () {
      for (final said in [
        'No extension will be given',
        'No calculators allowed',
        'None of the derivations will be asked',
        'Nothing from chapter 5 will come in the paper',
        'No homework will be accepted by email',
        'No exam on Friday',
      ]) {
        expect(read('## Important\n- $said').important, [said], reason: said);
      }
    });
  });

  group('ticking', () {
    String tick(String markdown, String name) => NotesParser.toggleTask(
      markdown,
      [
        ...read(markdown).tasks,
        ...read(markdown).assignments,
      ].firstWhere((t) => t.text == name),
    );

    test('a junk line is written back clean', () {
      const before = '## Assignments\n* * [x] Assignment 1\n* * [x] Lab 4';
      final after = tick(before, 'Lab 4');
      expect(after, '## Assignments\n* * [x] Assignment 1\n* [x] Lab 4');
      expect(read(after).assignments.last.done, isTrue);
      expect(read(after).assignments.first.done, isFalse);
    });

    test('a tick made by an older version of the app still counts', () {
      // What 1.3.2 wrote when somebody ticked "* * [x] Assignment 1".
      final notes = read('## Assignments\n* [x] * [x] Assignment 1');
      expect(notes.assignments.single.text, 'Assignment 1');
      expect(notes.assignments.single.done, isTrue);
      final undone = tick(notes.rawMarkdown, 'Assignment 1');
      expect(undone, '## Assignments\n* [ ] Assignment 1');
    });

    test('works on every shape a list arrives in', () {
      const markdown =
          '## Tasks\n1. [ ] one\n☐ two\n[ ] three\n\\[ \\] four\n'
          '## Assignments\n### Assignment 1: ER diagram\n- 10 marks\n';
      for (final name in [
        'one',
        'two',
        'three',
        'four',
        'Assignment 1: ER diagram',
      ]) {
        final after = tick(markdown, name);
        final done = [...read(after).tasks, ...read(after).assignments];
        expect(
          [
            for (final t in done)
              if (t.done) t.text,
          ],
          [name],
          reason: name,
        );
        expect(tick(after, name).contains('[x]'), isFalse, reason: name);
      }
    });

    test('keeps Windows line endings where they were', () {
      const markdown = '## Tasks\r\n- [ ] one\r\n- [ ] two\r\n';
      expect(tick(markdown, 'one'), '## Tasks\r\n- [x] one\r\n- [ ] two\r\n');
    });

    test('follows the item when the notes moved underneath it', () {
      const seen = '## Tasks\n- [ ] one\n- [ ] two';
      final task = read(seen).tasks.last;
      const now = '## Tasks\n- [ ] zero\n- [ ] one\n- [ ] two';
      expect(
        NotesParser.toggleTask(now, task),
        '## Tasks\n- [ ] zero\n- [ ] one\n- [x] two',
      );
    });

    test('does nothing when the item is gone', () {
      final task = read('## Tasks\n- [ ] one').tasks.single;
      const now = '## Tasks\n- [ ] something else entirely';
      expect(NotesParser.toggleTask(now, task), now);
    });
  });

  group('untickAll', () {
    test('writes one bullet and one empty box', () {
      expect(
        NotesParser.untickAll(
          '## Tasks\r\n* * [x] a\r\n- [X] b\r\n☑ c\r\n- [ ]\r\n* * d\r\n1. e',
        ),
        '## Tasks\n* [ ] a\n- [ ] b\n- [ ] c\n\n* d\n1. e',
      );
    });

    test('leaves prose, rules and code exactly as they were', () {
      const guide =
          '## Study Guide\n### Lists\nA `[]` is empty.\n* * *\n'
          '```yaml\n- - a\n- [x] b\n```\n| a | b |\n|---|---|\n**Bold** start';
      expect(NotesParser.untickAll(guide), guide);
    });

    test('changes nothing the second time', () {
      const reply = '## Tasks\n* * [x] a\n☐ b\n## Assignments\n- [] c';
      final once = NotesParser.untickAll(reply);
      expect(NotesParser.untickAll(once), once);
    });
  });

  group('carryTicks', () {
    test('finished work stays finished when the notes are replaced', () {
      const mine =
          '## Tasks\n- [x] Read chapter 4\n- [ ] Install Postgres\n'
          '## Assignments\n- [x] Lab 3 — due 2026-10-01';
      const better =
          '## Summary\nBetter notes.\n## Tasks\n- [ ] Install Postgres\n'
          '- [ ] Read chapter 4\n- [ ] Revise joins\n'
          '## Assignments\n- [ ] Lab 3 — due 2026-10-03 — one PDF';
      final merged = read(NotesParser.carryTicks(from: mine, to: better));
      expect(
        {for (final t in merged.tasks) t.text: t.done},
        {
          'Install Postgres': false,
          'Read chapter 4': true,
          'Revise joins': false,
        },
      );
      expect(merged.assignments.single.done, isTrue);
      expect(merged.assignments.single.due, DateTime(2026, 10, 3));
    });

    test('nothing to carry leaves the new notes untouched', () {
      const now = '## Tasks\n- [ ] a';
      expect(NotesParser.carryTicks(from: '', to: now), now);
    });
  });
}
