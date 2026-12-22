import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/errors/error_messages.dart';
import '../../../../core/permissions/permission_service.dart';
import '../../../../core/telemetry/telemetry.dart';
import '../../../../core/telemetry/telemetry_events.dart';
import '../../data/local/recording_dao.dart';
import '../../data/services/audio_recorder_service.dart';
import '../../data/services/photo_capture_service.dart';
import '../../data/services/storage_monitor_service.dart';
import 'recording_event.dart';
import 'recording_state.dart';

/// Recording BLoC: one recording at a time, for the whole app.
///
/// Coordinates between:
/// - [AudioRecorderService] for the sound itself
/// - [StorageMonitorService] for the room left
/// - [PhotoCaptureService] for photos of the board
/// - [PermissionService] for the microphone
/// - [RecordingDao], where a recording is written down from its first second,
///   so that one cut off by a dead phone is found again at the next start.
class RecordingBloc extends Bloc<RecordingBlocEvent, RecordingBlocState> {
  final AudioRecorderService _recorder;
  final StorageMonitorService _storage;
  final PhotoCaptureService _photos;
  final PermissionService _permissions;
  final RecordingDao _dao;
  final String Function() _newId;

  StreamSubscription<RecorderNews>? _newsSub;
  StreamSubscription<StorageStatus>? _storageSub;

  // The recording under way. Kept here rather than read back from the state,
  // which is a different class while paused or saving.
  String? _id;
  String _subjectId = '';
  String _title = '';
  bool _listed = false;
  bool _paused = false;
  bool _stopping = false;
  Duration _total = Duration.zero;
  int _partIndex = 0;
  double _level = 0;
  MicTrouble _trouble = MicTrouble.none;
  int _storageMB = -1;
  bool _storageLow = false;
  String? _roomLeft;
  bool _nearLimit = false;
  StopReason? _stopReason;
  final Set<int> _savedParts = {};
  List<CapturedPhoto> _photoList = const [];

  RecordingBloc({
    required AudioRecorderService recorderService,
    required StorageMonitorService storageMonitor,
    required PhotoCaptureService photoService,
    required PermissionService permissionService,
    required RecordingDao recordingDao,
    String Function()? newId,
  }) : _recorder = recorderService,
       _storage = storageMonitor,
       _photos = photoService,
       _permissions = permissionService,
       _dao = recordingDao,
       _newId = newId ?? const Uuid().v4,
       super(const RecordingIdle()) {
    on<StartRecordingEvent>(_onStart);
    on<PauseRecordingEvent>(_onPause);
    on<ResumeRecordingEvent>(_onResume);
    on<StopRecordingEvent>(_onStop);
    on<CapturePhotoEvent>(_onCapturePhoto);
    on<RecorderNewsEvent>(_onNews);
    on<StorageStatusChangedEvent>(_onStorage);
    on<ResetRecordingEvent>(_onReset);
    _newsSub = _recorder.news.listen((news) => add(RecorderNewsEvent(news)));
  }

  /// Whether a session is under way, paused, starting or being saved.
  bool get isActive =>
      state is RecordingInProgress ||
      state is RecordingPaused ||
      state is RecordingSaving ||
      state is RecordingRequestingPermissions;

  void _onReset(ResetRecordingEvent event, Emitter<RecordingBlocState> emit) {
    if (state is RecordingCompleted || state is RecordingError) {
      emit(const RecordingIdle());
    }
  }

  Future<void> _onStart(
    StartRecordingEvent event,
    Emitter<RecordingBlocState> emit,
  ) async {
    // A second tap, or a reminder tapped mid-lecture: the first recording
    // goes on, and nothing is started over it.
    if (isActive) return;
    emit(const RecordingRequestingPermissions());

    if (!await _permissions.requestMicrophone()) {
      emit(
        const RecordingError(
          message:
              'Lecto needs the microphone to record. Allow it in the phone’s '
              'settings, under Permissions → Microphone.',
          fixInSettings: true,
        ),
      );
      return;
    }

    final id = _newId();
    final now = DateTime.now();
    _id = id;
    _subjectId = event.subjectId;
    _title =
        event.title ??
        'Recording ${now.day}/${now.month} '
            '${now.hour}:${now.minute.toString().padLeft(2, '0')}';
    _paused = false;
    _total = Duration.zero;
    _partIndex = 0;
    _level = 0;
    _trouble = MicTrouble.none;
    _nearLimit = false;
    _stopReason = null;
    _savedParts.clear();
    _photoList = const [];
    _photos.reset();

    // Written down before the first second, so a recording cut off by a dead
    // phone is found and finished at the next start.
    _listed = false;
    try {
      await _dao.insertRecording(id: id, subjectId: _subjectId, title: _title);
      _listed = true;
    } catch (e) {
      // Tried again at the end. The sound matters more than the list.
      debugPrint('RecordingBloc: could not write the recording down: $e');
    }

    try {
      await _recorder.startRecording(id, title: _title);
    } catch (e) {
      if (_listed) {
        try {
          await _dao.deleteRecording(id);
        } catch (_) {
          // Left as an empty recording; the next start tidies it away.
        }
      }
      _id = null;
      unawaited(
        Telemetry.i.record(Ev.recordingFailed, {'reason': 'did_not_start'}),
      );
      emit(
        e is RecorderException
            ? RecordingError(message: e.message, fixInSettings: e.permission)
            : RecordingError(
                message: ErrorMessages.from(e, action: 'start recording'),
              ),
      );
      return;
    }

    emit(_live());
    unawaited(
      Telemetry.i.record(Ev.recordingStarted, {
        // An unfiled recording is the one that later has no subject to sort
        // itself into, so whether it started with one is worth knowing.
        'has_subject': event.subjectId.isNotEmpty,
        'named': event.title != null,
      }),
    );

    await _storageSub?.cancel();
    _storageSub = _storage.statusStream.listen(
      (status) => add(
        StorageStatusChangedEvent(
          availableMB: status.availableMB,
          isLow: status.isLow,
          roomLeft: status.roomLeft,
        ),
      ),
    );
    _storage.startMonitoring();
  }

  Future<void> _onPause(
    PauseRecordingEvent event,
    Emitter<RecordingBlocState> emit,
  ) async {
    if (state is! RecordingInProgress || _stopping) return;
    _paused = true;
    emit(_live());
    await _recorder.pauseRecording();
  }

  Future<void> _onResume(
    ResumeRecordingEvent event,
    Emitter<RecordingBlocState> emit,
  ) async {
    if (state is! RecordingPaused || _stopping) return;
    _paused = false;
    emit(_live());
    await _recorder.resumeRecording();
  }

  Future<void> _onStop(
    StopRecordingEvent event,
    Emitter<RecordingBlocState> emit,
  ) async {
    final id = _id;
    // Stop can arrive twice (the Stop button and the 8-hour limit, or a
    // double tap) and the second must not run any of this again.
    if (id == null || _stopping) return;
    if (state is! RecordingInProgress && state is! RecordingPaused) return;
    _stopping = true;
    try {
      emit(RecordingSaving(recordingId: id, totalDuration: _total));
      final result = await _recorder.stopRecording(keep: _keep);

      _storage.stopMonitoring();
      await _storageSub?.cancel();
      _storageSub = null;
      _id = null;

      if (result == null) {
        unawaited(
          Telemetry.i.record(Ev.recordingFailed, {
            'reason': 'no_result_on_stop',
          }),
        );
        emit(const RecordingIdle());
        return;
      }

      unawaited(
        Telemetry.i.record(Ev.recordingStopped, {
          'seconds': result.totalDuration.inSeconds,
          'chunks': result.totalChunks,
          if (_stopReason != null) 'reason': _stopReason!.name,
        }),
      );

      if (result.parts.isEmpty && _photoList.isEmpty) {
        try {
          await _dao.deleteRecording(id);
        } catch (_) {
          // An empty recording in the list is untidy, not harmful.
        }
        emit(
          const RecordingError(
            message:
                'Nothing was recorded: the microphone gave no sound. If you '
                'were in a call or another app was recording, try again now.',
          ),
        );
        return;
      }

      emit(
        RecordingCompleted(
          recordingId: id,
          totalDuration: result.totalDuration,
          totalChunks: result.totalChunks,
          totalPhotos: _photoList.length,
          recordingPath: result.recordingPath,
          stopReason: _stopReason,
          listed: _listed,
        ),
      );
    } finally {
      _stopping = false;
    }
  }

  /// Write the finished recording down. Runs while Android still has to keep
  /// the app alive for it.
  ///
  /// When it cannot, the recording keeps saying "recording", and the next
  /// start of the app finishes it from the files, which are safe either way.
  Future<void> _keep(RecordingResult result) async {
    try {
      if (!_listed) {
        await _dao.insertRecording(
          id: result.recordingId,
          subjectId: _subjectId,
          title: _title,
        );
        _listed = true;
      }
      for (final part in result.parts) {
        if (_savedParts.contains(part.index)) continue;
        await _savePart(result.recordingId, part);
      }
      await _dao.updateRecording(
        id: result.recordingId,
        status: 'completed',
        totalDurationMs: result.totalDuration.inMilliseconds,
      );
    } catch (e) {
      debugPrint('RecordingBloc: could not finish writing it down: $e');
      _listed = false;
    }
  }

  Future<void> _savePart(String recordingId, SavedPart part) async {
    await _dao.insertChunk(
      id: const Uuid().v4(),
      recordingId: recordingId,
      sequenceNumber: part.index,
      filePath: part.path,
      durationMs: part.length.inMilliseconds,
      sizeBytes: part.bytes,
    );
    _savedParts.add(part.index);
  }

  Future<void> _onCapturePhoto(
    CapturePhotoEvent event,
    Emitter<RecordingBlocState> emit,
  ) async {
    // The camera can still be open when the recording is stopped: the photo
    // belongs to it all the same.
    final id =
        _id ??
        switch (state) {
          RecordingSaving(:final recordingId) => recordingId,
          RecordingCompleted(:final recordingId) => recordingId,
          _ => null,
        };
    if (id == null) return;

    try {
      final photo = await _photos.registerPhoto(
        sourceFilePath: event.photoFilePath,
        recordingId: id,
        timestampInRecording: _total,
        currentChunkIndex: _partIndex,
      );
      _photoList = [..._photoList, photo];

      // Written down first, then the camera's copy goes. The other way round,
      // Android stopping the app in between left a photo in the lecture's
      // folder that the lecture did not know it had.
      try {
        await _dao.insertPhoto(
          id: photo.id,
          recordingId: photo.recordingId,
          chunkIndex: photo.chunkIndex,
          filePath: photo.filePath,
          timestampMs: photo.timestampMs,
          sizeBytes: photo.sizeBytes,
        );
      } catch (e) {
        debugPrint('RecordingBloc: could not write the photo down: $e');
      }

      // The camera's own copy is in the cache; ours is with the lecture.
      try {
        await File(event.photoFilePath).delete();
      } catch (_) {
        // The cache is cleared by Android in time anyway.
      }

      if (state is RecordingInProgress || state is RecordingPaused) {
        emit(_live());
      }
    } catch (e) {
      // A photo that failed must never interrupt the recording.
      debugPrint('RecordingBloc: photo not kept: $e');
    }
  }

  Future<void> _onNews(
    RecorderNewsEvent event,
    Emitter<RecordingBlocState> emit,
  ) async {
    final id = _id;
    switch (event.news) {
      case LevelNews(:final level):
        _level = level;
      case TimeNews(:final total, :final partIndex):
        _total = total;
        _partIndex = partIndex;
      case PartNews(:final part):
        if (id == null) return;
        try {
          await _savePart(id, part);
        } catch (e) {
          // Tried again when the recording stops.
          debugPrint('RecordingBloc: could not write part ${part.index}: $e');
        }
      case TroubleNews(:final trouble):
        _trouble = trouble;
        if (trouble == MicTrouble.lost) {
          unawaited(Telemetry.i.record(Ev.recordingInterrupted));
        }
      case NearLimitNews():
        _nearLimit = true;
      case MustStopNews(:final reason):
        _stopReason = reason;
        add(const StopRecordingEvent());
        return;
    }
    if (state is RecordingInProgress || state is RecordingPaused) {
      emit(_live());
    }
  }

  void _onStorage(
    StorageStatusChangedEvent event,
    Emitter<RecordingBlocState> emit,
  ) {
    _storageMB = event.availableMB;
    _storageLow = event.isLow;
    _roomLeft = event.roomLeft;
    if (state is RecordingInProgress || state is RecordingPaused) {
      emit(_live());
    }
  }

  /// The state of the recording under way, from what is known about it.
  RecordingBlocState _live() {
    final id = _id!;
    if (_paused) {
      return RecordingPaused(
        recordingId: id,
        totalDuration: _total,
        chunkIndex: _partIndex,
        completedChunks: _savedParts.length,
        photos: _photoList,
        availableStorageMB: _storageMB,
      );
    }
    return RecordingInProgress(
      recordingId: id,
      totalDuration: _total,
      chunkIndex: _partIndex,
      completedChunks: _savedParts.length,
      amplitude: _level,
      photos: _photoList,
      availableStorageMB: _storageMB,
      isStorageLow: _storageLow,
      roomLeft: _roomLeft,
      isNearMaxDuration: _nearLimit,
      trouble: _trouble,
    );
  }

  @override
  Future<void> close() async {
    await _newsSub?.cancel();
    await _storageSub?.cancel();
    _storage.stopMonitoring();
    return super.close();
  }
}
