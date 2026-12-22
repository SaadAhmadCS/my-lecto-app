import 'audio_files.dart';

/// Why a recording might be missing what is being said.
enum MicTrouble {
  none,

  /// The phone hands over silence: a call, another app, or the microphone
  /// switched off in the quick settings. Sound comes back by itself.
  silent,

  /// The microphone was taken away. Lecto keeps asking for it back.
  lost,
}

/// Why a recording ended without anybody pressing Stop.
enum StopReason {
  /// The longest a recording can be.
  tooLong,

  /// There is no room left on the phone.
  storageFull,
}

/// What the recorder has to say while it works.
sealed class RecorderNews {
  const RecorderNews();
}

/// How loud the room is, 0 to 1.
class LevelNews extends RecorderNews {
  const LevelNews(this.level);
  final double level;
}

/// How much has been recorded.
class TimeNews extends RecorderNews {
  const TimeNews({required this.total, required this.partIndex});
  final Duration total;
  final int partIndex;
}

/// A part of the lecture is finished and on the phone.
class PartNews extends RecorderNews {
  const PartNews(this.part);
  final SavedPart part;
}

class TroubleNews extends RecorderNews {
  const TroubleNews(this.trouble);
  final MicTrouble trouble;
}

/// The longest a recording can be is a quarter of an hour away.
class NearLimitNews extends RecorderNews {
  const NearLimitNews();
}

/// The recorder cannot go on. Whoever started it has to stop it, so that
/// ending this way saves the lecture exactly like pressing Stop does.
class MustStopNews extends RecorderNews {
  const MustStopNews(this.reason);
  final StopReason reason;
}
