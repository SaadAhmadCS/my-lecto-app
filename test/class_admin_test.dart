import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_admin_repo.dart';
import 'package:my_lecto/features/class_space/data/class_models.dart';

/// What a CR is shown, and in what order.
void main() {
  Classmate person(
    String name, {
    bool waiting = false,
    Duration ago = Duration.zero,
    bool recorder = false,
  }) => Classmate(
    userId: name,
    name: name,
    subjectId: 's1',
    status: waiting ? EnrolmentStatus.waiting : EnrolmentStatus.approved,
    isRecorder: recorder,
    requestedAt: DateTime.now().subtract(ago),
  );

  group('who the CR sees first', () {
    test('a waiting student never has to be scrolled to', () {
      final people = [
        person('Ahsan'),
        person('Zuhaib', waiting: true, ago: const Duration(minutes: 10)),
        person('Bilal'),
        person('Sana', waiting: true, ago: const Duration(hours: 3)),
      ]..sort(rosterOrder);

      // Waiting first, longest-waiting of those first, then by name.
      expect(people.map((p) => p.name), ['Sana', 'Zuhaib', 'Ahsan', 'Bilal']);
    });
  });

  group('how long somebody has waited', () {
    test('reads in the largest unit that is true', () {
      expect(
        person('a', ago: const Duration(seconds: 20)).waitingFor,
        'just now',
      );
      expect(
        person('a', ago: const Duration(minutes: 20)).waitingFor,
        '20 min ago',
      );
      expect(
        person('a', ago: const Duration(hours: 1, minutes: 5)).waitingFor,
        '1 hour ago',
      );
      expect(
        person('a', ago: const Duration(hours: 5)).waitingFor,
        '5 hours ago',
      );
      expect(
        person('a', ago: const Duration(days: 1, hours: 2)).waitingFor,
        '1 day ago',
      );
      expect(
        person('a', ago: const Duration(days: 3)).waitingFor,
        '3 days ago',
      );
    });
  });

  group('the gaps a CR cannot otherwise see', () {
    ManagedSubject subject({
      List<ClassSlot> slots = const [],
      List<String> recorders = const [],
    }) => ManagedSubject(
      id: 's1',
      name: 'Advanced Database Systems',
      color: '#2e78e6',
      isLab: false,
      slots: slots,
      enrolled: 30,
      waiting: 0,
      recorders: recorders,
    );

    test('nobody recording a subject is a flagged gap', () {
      // The thing that actually costs the class a lecture, and it is
      // invisible unless the screen says so.
      expect(subject().hasNobodyRecording, isTrue);
      expect(subject(recorders: const ['Ahmed']).hasNobodyRecording, isFalse);
    });

    test('a subject with no timetable is flagged too', () {
      // Until a CR enters it, forty students get no class reminders at all —
      // which is the single biggest thing joining a class was meant to give.
      expect(subject().hasNoTimetable, isTrue);
      expect(
        subject(
          slots: const [
            ClassSlot(weekday: 3, startMinute: 510, endMinute: 630),
          ],
        ).hasNoTimetable,
        isFalse,
      );
    });
  });
}
