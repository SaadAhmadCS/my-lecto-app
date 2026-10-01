import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_posts_dao.dart';

/// What a CR announces, and whether it belongs on somebody's list.
void main() {
  ClassPost post(String kind, {DateTime? done}) => ClassPost(
    id: 'p1',
    kind: kind,
    title: 'Assignment 3',
    author: 'Sana',
    createdAt: DateTime(2026, 10, 1),
    doneAt: done,
  );

  group('what counts as work', () {
    test('an assignment or a quiz goes on the list', () {
      expect(post('assignment').isWork, isTrue);
      expect(post('quiz').isWork, isTrue);
    });

    test('news does not', () {
      // Putting "class cancelled" in Tasks would mean ticking off a thing
      // nobody has to do.
      expect(post('cancelled').isWork, isFalse);
      expect(post('notice').isWork, isFalse);
      expect(post('slides').isWork, isFalse);
    });

    test('an unknown kind is treated as news, not as work', () {
      expect(post('something-new').isWork, isFalse);
    });
  });

  group('ticking one off', () {
    test('is remembered', () {
      expect(post('assignment').done, isFalse);
      expect(post('assignment', done: DateTime(2026, 10, 2)).done, isTrue);
    });
  });

  group('reading a row back', () {
    test('a row with everything reads through', () {
      final p = ClassPost.fromRow({
        'id': 'p1',
        'kind': 'quiz',
        'title': 'Quiz 2 — chapters 4 and 5',
        'body': 'Bring a calculator',
        'due_at': '2026-10-06T00:00:00.000',
        'author': 'Sana',
        'created_at': '2026-10-01T18:30:00.000',
        'subject_id': 'local-1',
        'subject_name': 'Advanced Database Systems',
        'color': '#2e78e6',
        'done_at': null,
      });
      expect(p.title, startsWith('Quiz 2'));
      expect(p.isWork, isTrue);
      expect(p.dueAt, isNotNull);
      expect(p.subjectColor, '#2e78e6');
      expect(p.done, isFalse);
    });

    test('a row missing everything optional still reads', () {
      // These rows come off a server. A missing field has to mean "not that",
      // never a crash on Tasks, which is a tab somebody opens every day.
      final p = ClassPost.fromRow({
        'id': 'p2',
        'title': 'Something',
        'author': 'a CR',
        'created_at': 'not a date',
      });
      expect(p.kind, 'notice');
      expect(p.dueAt, isNull);
      expect(p.subjectName, isNull);
      expect(p.createdAt, isNotNull, reason: 'falls back to now');
    });
  });
}
