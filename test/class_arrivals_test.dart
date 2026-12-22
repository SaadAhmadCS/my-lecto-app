import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_populator.dart';
import 'package:my_lecto/features/class_space/services/class_arrivals.dart';
import 'package:my_lecto/features/class_space/services/push_service.dart';

/// What the one notification says.
///
/// The populator works silently, which is the point — but silence is also how
/// four lectures and two deadlines arrive overnight and nobody notices. And
/// the name matters: doing the work for the class is otherwise invisible.
void main() {
  group('what turned up', () {
    test('lectures alone', () {
      const a = Populated(lectures: 3, names: ['Ahmed']);
      expect(ClassArrivals.titleFor(a), '3 lectures from your class');
      expect(ClassArrivals.bodyFor(a), startsWith('Thanks to Ahmed.'));
    });

    test('one lecture reads as one', () {
      expect(
        ClassArrivals.titleFor(const Populated(lectures: 1)),
        '1 lecture from your class',
      );
    });

    test('lectures and announcements together', () {
      const a = Populated(
        lectures: 2,
        posts: 1,
        work: 1,
        names: ['Ahmed', 'Sana'],
      );
      expect(
        ClassArrivals.titleFor(a),
        '2 lectures and 1 announcement from your class',
      );
      expect(ClassArrivals.bodyFor(a), contains('Ahmed and Sana'));
      expect(ClassArrivals.bodyFor(a), contains('tasks'));
    });

    test('a class cancelled is not sent looking in the tasks', () {
      const a = Populated(posts: 1, names: ['Sana']);
      expect(ClassArrivals.titleFor(a), '1 announcement from your class');
      expect(ClassArrivals.bodyFor(a), isNot(contains('tasks')));
      expect(ClassArrivals.payloadFor(a), PushService.newsPayload);
    });

    test('an assignment opens the tasks', () {
      const a = Populated(posts: 2, work: 2, names: ['Sana']);
      expect(ClassArrivals.bodyFor(a), contains('tasks'));
      expect(ClassArrivals.payloadFor(a), PushService.classPayload);
    });

    test('a crowd is named, then counted', () {
      const a = Populated(
        lectures: 4,
        names: ['Ahmed', 'Sana', 'Bilal', 'Zuhaib'],
      );
      // Naming four people in a notification is a wall of text; naming none
      // of them wastes the only thanks a recorder ever gets.
      expect(
        ClassArrivals.bodyFor(a),
        'Thanks to Ahmed, Sana and 2 others. In your subjects, ready to go over.',
      );
    });
  });

  group('just approved', () {
    test('subjects alone means a CR let them in', () {
      // The thing they have been waiting for, so it is said first rather
      // than as "0 lectures".
      const a = Populated(subjects: 4);
      expect(ClassArrivals.titleFor(a), 'You are in — 4 subjects added');
      expect(ClassArrivals.bodyFor(a), contains('timetable'));
    });

    test('one subject reads as one', () {
      expect(
        ClassArrivals.titleFor(const Populated(subjects: 1)),
        'You are in — 1 subject added',
      );
    });
  });

  group('nothing happened', () {
    test('is nothing to say', () {
      expect(const Populated().anything, isFalse);
    });
  });
}
