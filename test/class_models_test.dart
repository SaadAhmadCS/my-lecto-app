import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/class_space/data/class_models.dart';

/// Reading the class off the wire.
///
/// All of this arrives as JSON from a server, on a phone with one bar in a
/// concrete lecture theatre. A field that is missing or the wrong shape has
/// to mean "not that" — never a crash on the screen the student opens first.
void main() {
  group('whether you are in a subject yet', () {
    test('only an explicit approval counts', () {
      expect(EnrolmentStatus.from('approved'), EnrolmentStatus.approved);
      expect(EnrolmentStatus.from('pending'), EnrolmentStatus.waiting);
    });

    test('an unreadable status leaves you waiting', () {
      // The opposite of how the old membership flag failed, on purpose.
      // Nothing is lost by waiting; letting the wrong person read a class's
      // lectures cannot be taken back.
      expect(EnrolmentStatus.from(null), EnrolmentStatus.waiting);
      expect(EnrolmentStatus.from(''), EnrolmentStatus.waiting);
      expect(EnrolmentStatus.from('APPROVED'), EnrolmentStatus.waiting);
    });
  });

  group('a class on the timetable', () {
    ClassSlot? slot(Map<String, dynamic> json) => ClassSlot.fromJson(json);

    test('a normal slot reads through', () {
      final s = slot({
        'weekday': 2,
        'start': 810,
        'end': 930,
        'room': 'Lab-4',
      })!;
      expect(s.weekday, 2);
      expect(s.startMinute, 810);
      expect(s.endMinute, 930);
      expect(s.room, 'Lab-4');
    });

    test('no room is no room, not an empty one', () {
      expect(slot({'weekday': 1, 'start': 510, 'end': 600})!.room, isNull);
      expect(
        slot({'weekday': 1, 'start': 510, 'end': 600, 'room': '  '})!.room,
        isNull,
      );
    });

    test('a slot with no day or no time is dropped, not guessed at', () {
      // Showing it anyway would put a lecture at midnight on a Monday, and
      // then fire a reminder for it.
      expect(slot({'start': 510, 'end': 600}), isNull);
      expect(slot({'weekday': 3, 'end': 600}), isNull);
      expect(slot({'weekday': 3, 'start': 510}), isNull);
    });

    test('an impossible day or a backwards time is dropped', () {
      expect(slot({'weekday': 0, 'start': 510, 'end': 600}), isNull);
      expect(slot({'weekday': 8, 'start': 510, 'end': 600}), isNull);
      expect(slot({'weekday': 3, 'start': 600, 'end': 600}), isNull);
      expect(slot({'weekday': 3, 'start': 700, 'end': 600}), isNull);
    });
  });

  group('a subject this phone takes', () {
    test('reads through, with its classes', () {
      final s = EnrolledSubject.fromJson({
        'subject_id': 's1',
        'subject': 'Advanced Database Systems',
        'teacher': 'Athar',
        'color': '#2e78e6',
        'is_lab': false,
        'class_id': 'c1',
        'class_name': 'BCS-6A',
        'status': 'approved',
        'is_recorder': true,
        'is_cr': false,
        'slots': [
          {'weekday': 3, 'start': 510, 'end': 630, 'room': 'F-11'},
          {'weekday': 2, 'start': 810, 'end': 990, 'room': 'Lab-4'},
        ],
      })!;

      expect(s.name, 'Advanced Database Systems');
      expect(s.className, 'BCS-6A');
      expect(s.isApproved, isTrue);
      expect(s.isRecorder, isTrue);
      expect(s.slots.length, 2);
      expect(s.slots.first.room, 'F-11');
    });

    test('a bad slot does not take the subject down with it', () {
      final s = EnrolledSubject.fromJson({
        'subject_id': 's1',
        'subject': 'Theory of Automata',
        'class_id': 'c1',
        'status': 'approved',
        'slots': [
          {'weekday': 1, 'start': 510, 'end': 600},
          {'weekday': 1, 'start': 510},
          {'room': 'F-02'},
        ],
      })!;
      expect(s.slots.length, 1, reason: 'the good one survives');
      expect(s.name, 'Theory of Automata');
    });

    test('no id, no name or no class means no subject', () {
      expect(
        EnrolledSubject.fromJson({'subject': 'X', 'class_id': 'c1'}),
        isNull,
      );
      expect(
        EnrolledSubject.fromJson({'subject_id': 's', 'class_id': 'c1'}),
        isNull,
      );
      expect(
        EnrolledSubject.fromJson({
          'subject_id': 's',
          'subject': '  ',
          'class_id': 'c1',
        }),
        isNull,
      );
      expect(
        EnrolledSubject.fromJson({'subject_id': 's', 'subject': 'X'}),
        isNull,
      );
    });

    test('survives a round trip through the cache', () {
      const before = EnrolledSubject(
        subjectId: 's1',
        name: 'Linear Algebra',
        classId: 'c1',
        className: 'BCS-6A',
        status: EnrolmentStatus.approved,
        teacher: 'Sabahat',
        isRecorder: true,
        isCr: true,
        slots: [
          ClassSlot(weekday: 1, startMinute: 510, endMinute: 600, room: 'G-09'),
        ],
      );
      final after = EnrolledSubject.fromJson(before.toJson())!;

      expect(after.name, before.name);
      expect(after.teacher, before.teacher);
      expect(after.status, before.status);
      expect(after.isRecorder, isTrue);
      expect(after.isCr, isTrue);
      expect(after.slots.single.room, 'G-09');
    });
  });

  group('a class you have just typed the code for', () {
    final preview = ClassPreview.fromJson({
      'id': 'c1',
      'name': 'BCS-6A',
      'university': 'Riphah',
      'department': 'Computing',
      'subjects': [
        {'id': 's1', 'name': 'Linear Algebra'},
        {'id': 's2', 'name': 'Theory of Automata', 'status': 'pending'},
        {'id': 's3', 'name': 'Machine Learning', 'status': 'approved'},
        {'name': 'no id at all'},
      ],
    })!;

    test('reads through, dropping anything unusable', () {
      expect(preview.name, 'BCS-6A');
      expect(preview.subjects.length, 3);
    });

    test('only offers what has not been asked for already', () {
      // Offering a subject they are already in would let them ask twice and
      // make the CR approve the same person again.
      expect(preview.onOffer.map((s) => s.name), ['Linear Algebra']);
    });
  });

  group('where a would-be CR stands', () {
    test('never asked', () {
      final s = CrStatus.fromJson({'status': 'none', 'has_class': false});
      expect(s.state, CrState.none);
      expect(s.mayCreate, isFalse);
    });

    test('asked, and waiting', () {
      final s = CrStatus.fromJson({
        'status': 'pending',
        'asked_at': '2026-10-01T09:00:00Z',
        'section': 'BCS-6A',
        'has_class': false,
      });
      expect(s.state, CrState.waiting);
      expect(s.section, 'BCS-6A');
      expect(s.askedAt, isNotNull);
      expect(s.mayCreate, isFalse);
    });

    test('verified, and has not made the class yet', () {
      final s = CrStatus.fromJson({'status': 'approved', 'has_class': false});
      expect(s.mayCreate, isTrue);
    });

    test('verified, but the class already exists', () {
      // One verification is one class. Showing the form again would let a CR
      // make a second class and split their own section in two.
      final s = CrStatus.fromJson({'status': 'approved', 'has_class': true});
      expect(s.state, CrState.verified);
      expect(s.mayCreate, isFalse);
    });

    test('turned down, with the reason', () {
      final s = CrStatus.fromJson({
        'status': 'refused',
        'note': 'Ask your teacher to confirm and try again',
      });
      expect(s.state, CrState.refused);
      expect(s.note, contains('teacher'));
      expect(s.mayCreate, isFalse);
    });
  });
}
