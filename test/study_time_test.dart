import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/study_time/data/study_backlog.dart';
import 'package:my_lecto/features/study_time/data/study_plan.dart';
import 'package:my_lecto/features/study_time/services/study_reminder_service.dart';

WaitingLecture _lecture(String subject, {int daysAgo = 0, int minutes = 90}) =>
    WaitingLecture(
      id: '$subject-$daysAgo',
      title: '$subject lecture',
      subject: subject,
      recordedAt: DateTime.now().subtract(Duration(days: daysAgo)),
      minutes: minutes,
      hasNotes: true,
    );

void main() {
  group('how long today asks for', () {
    const plan = StudyPlan(
      enabled: true,
      classDayMinutes: 120,
      freeDayMinutes: 300,
    );

    test('a teaching day asks for the shorter stretch', () {
      expect(plan.minutesFor(hasClasses: true), 120);
    });

    test('a day off asks for the longer one', () {
      expect(plan.minutesFor(hasClasses: false), 300);
    });

    test('each has its own hour to start', () {
      const withTimes = StudyPlan(
        classDayStart: StudyTime(17, 30),
        freeDayStart: StudyTime(10, 0),
      );
      expect(withTimes.startFor(hasClasses: true).label, '5:30 pm');
      expect(withTimes.startFor(hasClasses: false).label, '10:00 am');
    });

    test('durations read the way a person says them', () {
      expect(StudyPlan.say(120), '2 h');
      expect(StudyPlan.say(90), '1 h 30 m');
      expect(StudyPlan.say(45), '45 m');
      expect(StudyPlan.say(360), '6 h');
    });
  });

  group('what is waiting', () {
    test('nothing waiting says so', () {
      const backlog = StudyBacklog.empty();
      expect(backlog.isEmpty, isTrue);
      expect(backlog.line, contains('up to date'));
    });

    test('today alone names the subjects', () {
      final backlog = StudyBacklog(
        today: [_lecture('Machine Learning'), _lecture('Linear Algebra')],
        earlier: const [],
      );
      expect(backlog.line, 'Today: Machine Learning and Linear Algebra');
      expect(backlog.total, 2);
      expect(backlog.minutes, 180);
    });

    test('a pile from before is counted apart from today', () {
      final backlog = StudyBacklog(
        today: [_lecture('Machine Learning')],
        earlier: [
          _lecture('Theory of Automata', daysAgo: 2),
          _lecture('Cyber Security', daysAgo: 3),
        ],
      );
      expect(backlog.line, startsWith('Today, plus 2 from before'));
      expect(backlog.total, 3);
    });

    test('older ones on their own are not called today', () {
      final backlog = StudyBacklog(
        today: const [],
        earlier: [_lecture('Cyber Security', daysAgo: 4)],
      );
      expect(backlog.line, startsWith('1 still waiting'));
    });

    test('a subject is named once, however many of its lectures wait', () {
      final backlog = StudyBacklog(
        today: [_lecture('Machine Learning'), _lecture('Machine Learning')],
        earlier: const [],
      );
      expect(backlog.line, 'Today: Machine Learning');
    });
  });

  group('what the reminder says', () {
    const plan = StudyPlan(
      enabled: true,
      classDayMinutes: 120,
      freeDayMinutes: 360,
    );

    test('it names the subjects rather than asking for hours', () {
      final (title, body) = StudyReminderService.wordingFor(
        plan: plan,
        hasClasses: true,
        backlog: StudyBacklog(
          today: [_lecture('Machine Learning')],
          earlier: const [],
        ),
      );
      expect(title, contains('before it piles up'));
      expect(body, contains('Machine Learning'));
      expect(body, contains('2 h'));
    });

    test('a free day offers its longer stretch', () {
      final (title, body) = StudyReminderService.wordingFor(
        plan: plan,
        hasClasses: false,
        backlog: StudyBacklog(
          today: const [],
          earlier: [_lecture('Cyber Security', daysAgo: 2)],
        ),
      );
      expect(title, contains('6 h'));
      expect(body, contains('Cyber Security'));
    });

    test('with nothing waiting it does not invent work', () {
      final (title, body) = StudyReminderService.wordingFor(
        plan: plan,
        hasClasses: false,
        backlog: const StudyBacklog.empty(),
      );
      expect(title, contains('free day'));
      expect(body, contains('Nothing is waiting'));
    });

    test('the late nudge only fires for lectures from today', () {
      expect(
        StudyReminderService.catchUpWording(const StudyBacklog.empty()),
        isNull,
      );
      expect(
        StudyReminderService.catchUpWording(
          StudyBacklog(
            today: const [],
            earlier: [_lecture('Cyber Security', daysAgo: 3)],
          ),
        ),
        isNull,
        reason: 'an old lecture is not a reason to buzz someone at night',
      );

      final words = StudyReminderService.catchUpWording(
        StudyBacklog(
          today: [_lecture('Machine Learning'), _lecture('Linear Algebra')],
          earlier: const [],
        ),
      );
      expect(words, isNotNull);
      expect(words!.$1, contains('2 lectures'));
      expect(words.$2, contains('Machine Learning'));
    });

    test('a future day states the plan without naming lectures', () {
      final (title, body) = StudyReminderService.standingWording(
        plan: plan,
        hasClasses: true,
      );
      expect(title, contains('2 h'));
      // Sent days from now, "Today: Machine Learning" would name a lecture
      // that may never have been recorded.
      expect(body, isNot(contains('Machine Learning')));
      expect(body, isNot(matches(RegExp(r'\d+ from before'))));

      final free = StudyReminderService.standingWording(
        plan: plan,
        hasClasses: false,
      );
      expect(free.$1, contains('6 h'));
    });

    test('a future night asks rather than claims a backlog it cannot know', () {
      final (title, body) = StudyReminderService.standingCatchUp();
      expect(title, isNotEmpty);
      expect(body, contains('today\'s lectures'));
      // Nothing in it may assert a count or a subject: on a day that has not
      // happened yet, either would be invented.
      expect(body, isNot(matches(RegExp(r'\d+ lecture'))));
      expect(title, isNot(contains('still unread')));
    });
  });
}
