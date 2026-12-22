import 'package:equatable/equatable.dart';

import '../../data/services/recorder_news.dart';

/// Events for the Recording BLoC.
sealed class RecordingBlocEvent extends Equatable {
  const RecordingBlocEvent();

  @override
  List<Object?> get props => [];
}

/// Start a new recording in the given subject.
class StartRecordingEvent extends RecordingBlocEvent {
  final String subjectId;
  final String? title;

  const StartRecordingEvent({required this.subjectId, this.title});

  @override
  List<Object?> get props => [subjectId, title];
}

/// Pause the current recording.
class PauseRecordingEvent extends RecordingBlocEvent {
  const PauseRecordingEvent();
}

/// Resume a paused recording.
class ResumeRecordingEvent extends RecordingBlocEvent {
  const ResumeRecordingEvent();
}

/// Stop and save the current recording.
class StopRecordingEvent extends RecordingBlocEvent {
  const StopRecordingEvent();
}

/// Clear a finished or failed session so the next one starts fresh.
///
/// The bloc lives for the whole app so a recording survives leaving its
/// screen; this is what returns it to idle afterwards. Ignored mid-recording.
class ResetRecordingEvent extends RecordingBlocEvent {
  const ResetRecordingEvent();
}

/// A photo of the board, taken during the recording.
class CapturePhotoEvent extends RecordingBlocEvent {
  final String photoFilePath;

  const CapturePhotoEvent({required this.photoFilePath});

  @override
  List<Object?> get props => [photoFilePath];
}

/// Internal: something the recorder had to say.
class RecorderNewsEvent extends RecordingBlocEvent {
  final RecorderNews news;

  const RecorderNewsEvent(this.news);

  @override
  List<Object?> get props => [news];
}

/// Internal: storage status changed.
class StorageStatusChangedEvent extends RecordingBlocEvent {
  final int availableMB;
  final bool isLow;

  /// "Room for about 40 min more", when it is low.
  final String? roomLeft;

  const StorageStatusChangedEvent({
    required this.availableMB,
    required this.isLow,
    this.roomLeft,
  });

  @override
  List<Object?> get props => [availableMB, isLow, roomLeft];
}
