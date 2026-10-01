import 'package:shared_preferences/shared_preferences.dart';

/// Whether the first run has been done.
///
/// One flag, deliberately. Resumable multi-step onboarding sounds thorough
/// but means somebody who quits on step three is asked about microphones
/// again on a Tuesday morning when they only wanted to record a lecture.
/// Finish it or skip it; either way it does not come back.
class OnboardingState {
  static const _key = 'onboardingDone';

  static Future<bool> isDone() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key) ?? false;
  }

  static Future<void> markDone() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, true);
  }

  /// For testing on a real phone without wiping the app's data.
  static Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
