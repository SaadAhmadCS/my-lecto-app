/// App-wide constants
class AppConstants {
  AppConstants._();

  static const String appName = 'Lecto';
  static const String appTagline = 'Never miss a word.';

  /// Where the app is handed out, and where /study opens a class on a laptop
  /// or an iPhone.
  static const String site = 'https://my-lecto.pages.dev';

  // Recording
  /// Minutes of audio per part of a lecture.
  ///
  /// No longer about safety: every second is on the phone as it is spoken,
  /// and the microphone is not stopped between parts. Parts are what a long
  /// lecture is shared to an AI in, and are merged into one file otherwise.
  ///
  /// Overridable so a long lecture's chunk count can be reproduced in minutes
  /// rather than hours:
  /// `flutter run --dart-define=CHUNK_MINUTES=1`
  static const int defaultChunkDurationMinutes = int.fromEnvironment(
    'CHUNK_MINUTES',
    defaultValue: 15,
  );
  static const int minChunkDurationMinutes = 5;
  static const int maxChunkDurationMinutes = 30;
  // Plain AAC at 32kbps mono: a 3-hour lecture is about 43MB. Plain AAC
  // rather than HE-AAC because only plain AAC can be saved as it is spoken,
  // which is what makes a lecture survive the app being ended. Speech is
  // clear at this rate, and each part becomes an .m4a, which every AI app
  // accepts, once it is finished.
  static const int audioSampleRate = 22050;
  static const int audioBitRate = 32000;

  // REC-016: sessions stop automatically at 8 hours, with a warning 15 min before
  static const Duration maxRecordingDuration = Duration(hours: 8);
  static const Duration maxRecordingWarningAt = Duration(hours: 7, minutes: 45);

  // Storage
  static const int storageWarningThresholdMB = 500;
  static const int storageCriticalThresholdMB = 100;
  static const int audioRetentionDays = 7;

  // API
  static const Duration apiTimeout = Duration(seconds: 30);
  static const Duration uploadTimeout = Duration(minutes: 5);
  static const int maxRetryAttempts = 3;

  // UI
  static const Duration splashDuration = Duration(seconds: 2);
  static const int maxSubjectNameLength = 50;
  static const int maxRecordingTitleLength = 100;
}
