import 'package:equatable/equatable.dart';

import '../../data/services/photo_capture_service.dart';
import '../../data/services/recorder_news.dart';

/// States for the Recording BLoC.
sealed class RecordingBlocState extends Equatable {
  const RecordingBlocState();

  @override
  List<Object?> get props => [];
}

/// Ready to start a recording.
class RecordingIdle extends RecordingBlocState {
  const RecordingIdle();
}

/// Asking for the microphone, and waiting for its first sound.
class RecordingRequestingPermissions extends RecordingBlocState {
  const RecordingRequestingPermissions();
}

/// Actively recording audio.
class RecordingInProgress extends RecordingBlocState {
  final String recordingId;

  /// How much sound has really been recorded.
  final Duration totalDuration;
  final int chunkIndex;
  final int completedChunks;
  final double amplitude;
  final List<CapturedPhoto> photos;
  final int availableStorageMB;
  final bool isStorageLow;

  /// "Room for about 40 min more", when it is low.
  final String? roomLeft;
  final bool isNearMaxDuration;

  /// Why the lecture may not be being heard, if it is not.
  final MicTrouble trouble;

  const RecordingInProgress({
    required this.recordingId,
    this.totalDuration = Duration.zero,
    this.chunkIndex = 0,
    this.completedChunks = 0,
    this.amplitude = 0.0,
    this.photos = const [],
    this.availableStorageMB = -1,
    this.isStorageLow = false,
    this.roomLeft,
    this.isNearMaxDuration = false,
    this.trouble = MicTrouble.none,
  });

  String get formattedDuration => _clock(totalDuration);

  @override
  List<Object?> get props => [
    recordingId,
    totalDuration,
    chunkIndex,
    completedChunks,
    amplitude,
    photos,
    availableStorageMB,
    isStorageLow,
    roomLeft,
    isNearMaxDuration,
    trouble,
  ];
}

/// Recording is paused.
class RecordingPaused extends RecordingBlocState {
  final String recordingId;
  final Duration totalDuration;
  final int chunkIndex;
  final int completedChunks;
  final List<CapturedPhoto> photos;
  final int availableStorageMB;

  const RecordingPaused({
    required this.recordingId,
    required this.totalDuration,
    this.chunkIndex = 0,
    this.completedChunks = 0,
    this.photos = const [],
    this.availableStorageMB = -1,
  });

  String get formattedDuration => _clock(totalDuration);

  @override
  List<Object?> get props => [
    recordingId,
    totalDuration,
    chunkIndex,
    completedChunks,
    photos,
    availableStorageMB,
  ];
}

/// Stop was pressed and the last of it is being written down. A second or
/// two, but not a moment to close the app in.
class RecordingSaving extends RecordingBlocState {
  final String recordingId;
  final Duration totalDuration;

  const RecordingSaving({
    required this.recordingId,
    required this.totalDuration,
  });

  @override
  List<Object?> get props => [recordingId, totalDuration];
}

/// Recording has been stopped and saved.
class RecordingCompleted extends RecordingBlocState {
  final String recordingId;
  final Duration totalDuration;
  final int totalChunks;
  final int totalPhotos;
  final String recordingPath;

  /// Why it ended, when it was not somebody pressing Stop.
  final StopReason? stopReason;

  /// False when the audio is safe on the phone but could not be written into
  /// the list of lectures. Opening the app again puts it there.
  final bool listed;

  const RecordingCompleted({
    required this.recordingId,
    required this.totalDuration,
    required this.totalChunks,
    required this.totalPhotos,
    required this.recordingPath,
    this.stopReason,
    this.listed = true,
  });

  bool get stoppedAtMaxDuration => stopReason == StopReason.tooLong;

  @override
  List<Object?> get props => [
    recordingId,
    totalDuration,
    totalChunks,
    totalPhotos,
    recordingPath,
    stopReason,
    listed,
  ];
}

/// A recording could not start, or recorded nothing.
class RecordingError extends RecordingBlocState {
  final String message;
  final bool canRetry;

  /// Fixed by allowing the microphone in the phone's settings.
  final bool fixInSettings;

  const RecordingError({
    required this.message,
    this.canRetry = true,
    this.fixInSettings = false,
  });

  @override
  List<Object?> get props => [message, canRetry, fixInSettings];
}

String _clock(Duration d) {
  final hours = d.inHours.toString().padLeft(2, '0');
  final minutes = (d.inMinutes % 60).toString().padLeft(2, '0');
  final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$hours:$minutes:$seconds';
}
