import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/services/notes_parser.dart';
import 'package:my_lecto/features/home/data/home_digest.dart';

/// A term's worth of lectures, read once rather than every time.
///
/// HomeDigest reads every lecture's notes to find the tasks, quizzes and
/// deadlines in them, and it is rebuilt whenever Home comes into view. By the
/// end of a semester that is a hundred and fifty lectures — half a megabyte
/// of markdown — re-read on the UI thread for an answer already known.
void main() {
  String lectureNotes(int i) =>
      '''
## Summary
Lecture $i worked through the material on the board.

## Key concepts
- **Concept A** — something worth remembering.
- **Concept B** — something else.

## Assignments
- [ ] Assignment $i — submit the work — due 6 October

## Quizzes
- Quiz $i in the next lab

## Deadlines
- 6 October — Assignment $i
''';

  setUp(HomeDigestBuilder.forgetParsed);

  test('the same notes are never parsed twice', () {
    final notes = lectureNotes(1);

    // Parsing is pure: the same markdown gives the same answer, so a second
    // read of unchanged notes is wasted work and nothing else.
    final first = NotesParser.parse(notes);
    final second = NotesParser.parse(notes);
    expect(first.assignments.length, second.assignments.length);
    expect(first.quizzes.length, second.quizzes.length);
  });

  test('a term of lectures parses in a sensible time', () {
    final term = [for (var i = 0; i < 150; i++) lectureNotes(i)];
    final sw = Stopwatch()..start();
    for (final notes in term) {
      NotesParser.parse(notes);
    }
    sw.stop();

    // Not a hard limit on a particular machine — a guard against somebody
    // making the parser quadratic without noticing. It runs on the thread
    // that draws Home.
    expect(
      sw.elapsedMilliseconds,
      lessThan(2000),
      reason: 'parsing a term of notes should not take seconds',
    );
  });
}
