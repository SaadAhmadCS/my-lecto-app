import 'package:shared_preferences/shared_preferences.dart';

/// What the person has agreed to share, in their words rather than ours.
///
/// Two separate yes-or-nos, because they are genuinely different questions.
/// "How often does the share flow fail" needs nothing but counts. "Which
/// course gets skipped at 8am" needs the course's name, which is a different
/// ask and deserves a different answer.
///
/// Both default to false and stay false until somebody taps something. There
/// is no implied consent, no "by continuing you agree", and no first ping on
/// launch to say the app was installed.
class DataConsent {
  const DataConsent({
    this.usage = false,
    this.courseDetails = false,
    this.asked = false,
  });

  /// Counts, durations, which screen, which step failed. No free text.
  final bool usage;

  /// Course names and the shape of the timetable. Implies [usage].
  final bool courseDetails;

  /// Whether the question has been put to them at all. Until it has, the app
  /// must not send and must not nag.
  final bool asked;

  /// Nothing may be collected at all.
  bool get isOff => !usage;

  DataConsent copyWith({bool? usage, bool? courseDetails, bool? asked}) =>
      DataConsent(
        usage: usage ?? this.usage,
        // Turning usage off takes course details with it: keeping the second
        // yes alive under a no would be a trick.
        courseDetails: (usage ?? this.usage)
            ? (courseDetails ?? this.courseDetails)
            : false,
        asked: asked ?? this.asked,
      );

  @override
  String toString() =>
      'DataConsent(usage: $usage, courseDetails: $courseDetails, '
      'asked: $asked)';
}

/// Where the answer is kept. Plain preferences: it must be readable before
/// anything else starts up.
class DataConsentStore {
  static const _usageKey = 'consentUsage';
  static const _coursesKey = 'consentCourseDetails';
  static const _askedKey = 'consentAsked';

  static DataConsent? _cached;

  /// The last answer read, for code that cannot wait on a future.
  ///
  /// Before the first [read] this is a refusal, which is the safe direction
  /// to be wrong in.
  static DataConsent get cached => _cached ?? const DataConsent();

  static Future<DataConsent> read() async {
    final prefs = await SharedPreferences.getInstance();
    return _cached = DataConsent(
      usage: prefs.getBool(_usageKey) ?? false,
      courseDetails: prefs.getBool(_coursesKey) ?? false,
      asked: prefs.getBool(_askedKey) ?? false,
    );
  }

  static Future<void> write(DataConsent consent) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_usageKey, consent.usage);
    await prefs.setBool(_coursesKey, consent.courseDetails);
    await prefs.setBool(_askedKey, consent.asked);
    _cached = consent;
  }

  /// Forget the answer — used by "delete everything", so the question gets
  /// asked again rather than assumed.
  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_usageKey);
    await prefs.remove(_coursesKey);
    await prefs.remove(_askedKey);
    _cached = const DataConsent();
  }

  /// Test seam.
  static void overrideCacheForTesting(DataConsent? consent) =>
      _cached = consent;
}
