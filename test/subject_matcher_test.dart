import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/subjects/data/subject_matcher.dart';

/// The real groups inside the BCS 6-A community, against the real courses on
/// the phone. If this passes, setting the feature up is one tap per group
/// instead of ten trips through a dropdown.
void main() {
  const subjects = <Map<String, dynamic>>[
    {'id': 'adb', 'name': 'Advanced Database Systems', 'lab_of': null},
    {'id': 'adb-lab', 'name': 'Advanced Database Systems Lab', 'lab_of': 'adb'},
    {
      'id': 'ca',
      'name': 'Introduction to Computer Architecture',
      'lab_of': null,
    },
    {
      'id': 'ca-lab',
      'name': 'Introduction to Computer Architecture Lab',
      'lab_of': 'ca',
    },
    {'id': 'cys', 'name': 'Introduction to Cyber Security', 'lab_of': null},
    {
      'id': 'cys-lab',
      'name': 'Introduction to Cyber Security Lab',
      'lab_of': 'cys',
    },
    {'id': 'la', 'name': 'Linear Algebra', 'lab_of': null},
    {'id': 'ml', 'name': 'Machine Learning Fundamentals', 'lab_of': null},
    {
      'id': 'ml-lab',
      'name': 'Machine Learning Fundamentals Lab',
      'lab_of': 'ml',
    },
    {'id': 'toa', 'name': 'Theory of Automata', 'lab_of': null},
    {'id': 'unsorted', 'name': 'Unsorted', 'lab_of': null},
  ];

  String? guess(String group) => SubjectMatcher.guess(group, subjects);

  group('the course a group belongs to', () {
    test('an abbreviated course name', () {
      expect(guess('Advance Database'), 'adb');
      expect(guess('Cyber Security'), 'cys');
    });

    test('a course code and a semester tag are ignored', () {
      expect(guess('MTH-231 Linear Algebra FA26'), 'la');
      expect(guess('Automata Theory Sec A FA26'), 'toa');
    });

    test('an initialism finds its course', () {
      expect(guess('CA ( THEORY)'), 'ca');
      expect(guess('ML BCS 6A FA26 (THEORY)'), 'ml');
    });

    test('a lab group goes to the lab, not the theory course', () {
      expect(guess('CA (Lab) BCS 6A'), 'ca-lab');
      expect(guess('Machine Learning Lab BCS 6A'), 'ml-lab');
    });

    test('theory keeps away from the lab', () {
      expect(guess('ML BCS 6A FA26 (THEORY)'), isNot('ml-lab'));
      expect(guess('CA ( THEORY)'), isNot('ca-lab'));
    });

    test('a group about no course in particular is left alone', () {
      expect(guess('BCS 6-A Official'), isNull);
      expect(guess('General'), isNull);
      expect(guess('Announcements'), isNull);
      expect(guess('Thirfted Roots 👕👖'), isNull);
    });

    test('nothing is forced when there is no course to match', () {
      expect(SubjectMatcher.guess('Advance Database', const []), isNull);
    });
  });

  group('what counts as a meaningful word', () {
    test('section and semester markers are dropped', () {
      expect(SubjectMatcher.tokens('MTH-231 Linear Algebra FA26'), {
        'mathematics',
        'linear',
        'algebra',
      });
    });

    test('an initialism is expanded', () {
      expect(SubjectMatcher.tokens('ML Lab'), {'machine', 'learning', 'lab'});
    });

    test('course-title filler carries no weight', () {
      expect(SubjectMatcher.tokens('Introduction to Cyber Security'), {
        'cyber',
        'security',
      });
    });
  });
}
