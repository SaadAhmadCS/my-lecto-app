import 'package:shared_preferences/shared_preferences.dart';

/// How long you mean to study, and when.
///
/// A day with classes and a day without are not the same day: on a teaching
/// day there is an hour or two to go over what was just said, and on a free
/// day there is room to catch up on everything that did not get gone over.
/// The plan holds both, so the reminder can ask for what the day can give.
class StudyPlan {
  const StudyPlan({
    this.enabled = false,
    this.classDayMinutes = 120,
    this.classDayStart = const StudyTime(17, 0),
    this.freeDayMinutes = 300,
    this.freeDayStart = const StudyTime(10, 0),
    this.catchUpHour = 21,
    this.catchUp = true,
  });

  final bool enabled;

  /// On a day the timetable has classes.
  final int classDayMinutes;
  final StudyTime classDayStart;

  /// On a weekend, a holiday, or any day with nothing timetabled.
  final int freeDayMinutes;
  final StudyTime freeDayStart;

  /// A last nudge, if the day's lectures are still not gone over.
  final int catchUpHour;
  final bool catchUp;

  int minutesFor({required bool hasClasses}) =>
      hasClasses ? classDayMinutes : freeDayMinutes;

  StudyTime startFor({required bool hasClasses}) =>
      hasClasses ? classDayStart : freeDayStart;

  StudyPlan copyWith({
    bool? enabled,
    int? classDayMinutes,
    StudyTime? classDayStart,
    int? freeDayMinutes,
    StudyTime? freeDayStart,
    int? catchUpHour,
    bool? catchUp,
  }) => StudyPlan(
    enabled: enabled ?? this.enabled,
    classDayMinutes: classDayMinutes ?? this.classDayMinutes,
    classDayStart: classDayStart ?? this.classDayStart,
    freeDayMinutes: freeDayMinutes ?? this.freeDayMinutes,
    freeDayStart: freeDayStart ?? this.freeDayStart,
    catchUpHour: catchUpHour ?? this.catchUpHour,
    catchUp: catchUp ?? this.catchUp,
  );

  /// "2 h", "1 h 30 m", "45 m".
  static String say(int minutes) {
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    if (hours == 0) return '$rest m';
    if (rest == 0) return '$hours h';
    return '$hours h $rest m';
  }
}

/// A time of day, without a date attached to it.
class StudyTime {
  const StudyTime(this.hour, this.minute);

  final int hour;
  final int minute;

  int get asMinutes => hour * 60 + minute;

  /// "7:30 am"
  String get label {
    final suffix = hour < 12 ? 'am' : 'pm';
    final h = hour % 12 == 0 ? 12 : hour % 12;
    return '$h:${minute.toString().padLeft(2, '0')} $suffix';
  }

  @override
  bool operator ==(Object other) =>
      other is StudyTime && other.hour == hour && other.minute == minute;

  @override
  int get hashCode => Object.hash(hour, minute);
}

/// The plan, kept on the phone with everything else.
class StudyPlanStore {
  static const _key = 'studyPlan';

  /// Read without waiting on storage, once it has been read at least once.
  static StudyPlan? cached;

  static Future<StudyPlan> read() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_key);
    if (raw == null || raw.length < 7) return cached = const StudyPlan();

    int at(int i, int fallback) => int.tryParse(raw[i]) ?? fallback;
    return cached = StudyPlan(
      enabled: raw[0] == '1',
      classDayMinutes: at(1, 120),
      classDayStart: StudyTime(at(2, 17) ~/ 60, at(2, 17) % 60),
      freeDayMinutes: at(3, 300),
      freeDayStart: StudyTime(at(4, 600) ~/ 60, at(4, 600) % 60),
      catchUpHour: at(5, 21),
      catchUp: raw[6] == '1',
    );
  }

  static Future<void> write(StudyPlan plan) async {
    final prefs = await SharedPreferences.getInstance();
    cached = plan;
    await prefs.setStringList(_key, [
      plan.enabled ? '1' : '0',
      '${plan.classDayMinutes}',
      '${plan.classDayStart.asMinutes}',
      '${plan.freeDayMinutes}',
      '${plan.freeDayStart.asMinutes}',
      '${plan.catchUpHour}',
      plan.catchUp ? '1' : '0',
    ]);
  }
}
