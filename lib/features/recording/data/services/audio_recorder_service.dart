// ignore_for_file: prefer_initializing_formals
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/errors/error_messages.dart';
import 'audio_cleanup_service.dart';
import 'audio_files.dart';
import 'audio_part.dart';
import 'microphone.dart';
import 'recorder_news.dart';
import 'recording_keep_alive.dart';
import 'storage_monitor_service.dart';

export 'audio_files.dart' show SavedPart;
export 'recorder_news.dart';

/// A recording could not start. The message is written for the student.
class RecorderException implements Exception, ExplainedError {
  const RecorderException(this.message, {this.permission = false});

  @override
  final String message;

  /// Fixed by allowing the microphone in the phone's settings.
  final bool permission;

  @override
  String toString() => message;
}

/// What a finished recording left on the phone.
class RecordingResult {
  const RecordingResult({
    required this.recordingId,
    required this.parts,
    required this.recordingPath,
  });

  final String recordingId;

  /// In order. Empty when nothing at all was heard.
  final List<SavedPart> parts;
  final String recordingPath;

  Duration get totalDuration =>
      parts.fold(Duration.zero, (sum, part) => sum + part.length);

  int get totalChunks => parts.length;
}

/// How often the recorder looks at things. Tests use much shorter ones.
class RecorderTimings {
  const RecorderTimings({
    this.tick = const Duration(seconds: 1),
    this.meter = const Duration(milliseconds: 100),
    this.firstSound = const Duration(seconds: 5),
    this.quiet = const Duration(seconds: 4),
    this.silentFor = const Duration(seconds: 10),
    this.surelyEvery = 20,
    this.roomEvery = 30,
    this.noticeEvery = 60,
    this.retryWaits = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 15),
    ],
  });

  /// Sound is written to the file this often.
  final Duration tick;

  /// How often the level meter and the time on screen move.
  final Duration meter;

  /// How long a microphone has to give its first sound before it is taken
  /// not to have started.
  final Duration firstSound;

  /// No sound for this long while recording means the microphone has gone.
  final Duration quiet;

  /// Nothing but digital silence for this long is worth telling somebody.
  final Duration silentFor;

  /// Every this many ticks, the phone is made to put the file on its storage
  /// chip, so that even a pulled battery costs no more than that.
  final int surelyEvery;

  /// Every this many ticks, the room left on the phone is checked.
  final int roomEvery;

  /// Every this many ticks, the notification's clock is set right again.
  final int noticeEvery;

  /// How long to wait between tries to get the microphone back.
  final List<Duration> retryWaits;
}

/// Records a lecture into parts on the phone, and keeps recording it.
///
/// What it is built to survive, because each of these used to cost a lecture:
/// - a phone call, a voice note or a video in another app taking the
///   microphone: recording carries on, and gets the microphone back on its own;
/// - a microphone that says it started and did not: a recording only counts as
///   started once sound has actually arrived;
/// - Android ending the app: the sound is on the phone within about a second,
///   in a file that is whole at every moment;
/// - storage running out: the recording is stopped and saved like any other.
///
/// The time it reports is the length of the sound really recorded, so a
/// microphone that has gone quiet shows as a clock that has stopped.
class AudioRecorderService {
  AudioRecorderService({
    required StorageMonitorService storageMonitor,
    Microphone? microphone,
    AudioFiles files = const AudioFiles(),
    RecordingKeepAlive keepAlive = const RecordingKeepAlive(),
    Future<Directory> Function(String recordingId)? recordingDir,
    Duration Function()? clock,
    bool Function()? onScreen,
    this.timings = const RecorderTimings(),
  }) : _storage = storageMonitor,
       _mic = microphone ?? PhoneMicrophone(),
       _files = files,
       _keepAlive = keepAlive,
       _recordingDir = recordingDir ?? _defaultRecordingDir,
       _clock = clock ?? _monotonic(),
       _onScreen = onScreen ?? _appOnScreen;

  final StorageMonitorService _storage;
  final Microphone _mic;
  final AudioFiles _files;
  final RecordingKeepAlive _keepAlive;
  final Future<Directory> Function(String recordingId) _recordingDir;
  final Duration Function() _clock;
  final bool Function() _onScreen;
  final RecorderTimings timings;

  final _news = StreamController<RecorderNews>.broadcast();
  _Session? _session;
  bool _starting = false;

  /// The microphone is opened and closed one step at a time, in order.
  Future<void> _micTurn = Future.value();

  /// What happens while recording.
  Stream<RecorderNews> get news => _news.stream;

  /// Whether a recording is under way, paused or not.
  bool get isRecording => _session != null;
  bool get isPaused => _session?.paused ?? false;
  String? get currentRecordingId => _session?.id;
  Duration get totalDuration => _session?.total ?? Duration.zero;

  static Future<Directory> _defaultRecordingDir(String recordingId) async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'recordings', recordingId));
  }

  static Duration Function() _monotonic() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  static bool _appOnScreen() {
    try {
      final state = WidgetsBinding.instance.lifecycleState;
      return state == null ||
          state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive;
    } catch (_) {
      return true;
    }
  }

  /// Start recording [recordingId]. Returns once sound is really arriving.
  ///
  /// Throws [RecorderException], saying why, when it cannot start.
  Future<void> startRecording(
    String recordingId, {
    String title = '',
    int chunkMinutes = AppConstants.defaultChunkDurationMinutes,
  }) async {
    if (_session != null || _starting) {
      throw StateError('Already recording. Stop the recording first.');
    }
    _starting = true;
    _Session? session;
    try {
      if (!await _mic.allowed()) {
        throw const RecorderException(
          'Lecto is not allowed to use the microphone. Allow it in the '
          'phone’s settings, under Permissions → Microphone.',
          permission: true,
        );
      }

      final room = await _storage.checkStorage();
      if (!room.canRecord) {
        // Say what can be done about it. "Not enough space" on its own is a
        // dead end five minutes before a lecture, and most of the time the
        // space is sitting in old audio whose notes were made weeks ago.
        throw RecorderException(await _noSpaceMessage());
      }

      final folder = await _recordingDir(recordingId);
      await folder.create(recursive: true);
      final s = session = _Session(
        id: recordingId,
        folder: folder,
        title: title,
        partLength: Duration(minutes: math.max(1, chunkMinutes)),
      );
      s.part = _newPart(s, 0);
      _session = s;

      // Before the microphone: Android only lets a recording go on in the
      // background if it was asked for while the app was on screen.
      await _keepAlive.start(title);

      try {
        await _inTurn(() => _listen(s));
      } catch (e) {
        debugPrint('AudioRecorderService: no sound at start: $e');
        throw const RecorderException(
          'The microphone did not start. If you are in a call, or another app '
          'is recording, finish that and try again.',
        );
      }

      s.lastSound = _clock();
      s.tick = Timer.periodic(timings.tick, (_) => _onTick(s));
      s.meter = Timer.periodic(timings.meter, (_) => _onMeter(s));
      _emit(TimeNews(total: Duration.zero, partIndex: 0));
      debugPrint('AudioRecorderService: recording $recordingId');
    } catch (e) {
      final failed = session;
      if (failed != null) await _abandon(failed);
      if (e is RecorderException) rethrow;
      debugPrint('AudioRecorderService: could not start: $e');
      throw const RecorderException(
        'Lecto could not start recording. Try again in a moment.',
      );
    } finally {
      _starting = false;
    }
  }

  /// Stop listening for now. The recording carries on from here on [resumeRecording].
  Future<void> pauseRecording() async {
    final s = _session;
    if (s == null || s.ending || s.paused) return;
    s.paused = true;
    s.listening = false;
    s.silentSince = null;
    _stopWaiting(s);
    // The microphone goes back to the phone while paused: another app can
    // use it, and the "microphone in use" light goes out.
    await _inTurn(_closeMic);
    await _save(s, surely: true);
    unawaited(_keepAlive.show(title: s.title, elapsed: s.total, paused: true));
  }

  Future<void> resumeRecording() async {
    final s = _session;
    if (s == null || s.ending || !s.paused) return;
    s.paused = false;
    s.lastSound = _clock();
    unawaited(_keepAlive.show(title: s.title, elapsed: s.total));
    // Already trying to get the microphone back: it will carry on doing so.
    if (s.recovering) return;
    try {
      await _inTurn(() async {
        if (!_current(s) || s.paused) return;
        await _listen(s);
      });
    } catch (e) {
      debugPrint('AudioRecorderService: no sound after resuming: $e');
      unawaited(_recover(s));
    }
  }

  /// Stop, and save what is left.
  ///
  /// [keep] runs before Android is told the recording is over, so it can
  /// write the recording down while the app is still sure to be running.
  /// Asking twice gives both the same answer.
  Future<RecordingResult?> stopRecording({
    Future<void> Function(RecordingResult result)? keep,
  }) async {
    final s = _session;
    if (s == null) return null;
    if (s.ending) return s.result.future;
    s.ending = true;
    s.tick?.cancel();
    s.meter?.cancel();
    _stopWaiting(s);

    try {
      await _inTurn(_closeMic);
      s.closed = true;

      if (s.part.isEmpty) {
        await _discard(s.part);
      } else {
        _finish(s, s.part);
      }
      await Future.wait(s.finishing);

      final parts = [...s.saved]..sort((a, b) => a.index.compareTo(b.index));
      final result = RecordingResult(
        recordingId: s.id,
        parts: parts,
        recordingPath: s.folder.path,
      );
      if (keep != null) {
        try {
          await keep(result);
        } catch (e) {
          debugPrint('AudioRecorderService: could not keep ${s.id}: $e');
        }
      }
      s.result.complete(result);
      debugPrint(
        'AudioRecorderService: stopped ${s.id}, ${parts.length} part(s), '
        '${result.totalDuration.inSeconds}s',
      );
      return result;
    } catch (e) {
      if (!s.result.isCompleted) s.result.completeError(e);
      s.result.future.ignore();
      rethrow;
    } finally {
      await _keepAlive.stop();
      if (identical(_session, s)) _session = null;
    }
  }

  /// Give up on a recording that never got going, leaving nothing behind.
  Future<void> _abandon(_Session s) async {
    s.ending = true;
    s.closed = true;
    s.tick?.cancel();
    s.meter?.cancel();
    _stopWaiting(s);
    await _inTurn(_closeMic);
    await _discard(s.part);
    await _keepAlive.stop();
    if (identical(_session, s)) _session = null;
    try {
      // Only if nothing in it holds sound: it is a new folder, but it is
      // never worth being wrong about.
      final files = await s.folder.list(recursive: true).toList();
      var empty = true;
      for (final file in files.whereType<File>()) {
        if (await file.length() > 0) empty = false;
      }
      if (empty) await s.folder.delete(recursive: true);
    } catch (e) {
      debugPrint('AudioRecorderService: could not tidy ${s.folder.path}: $e');
    }
  }

  /// Open the microphone, and wait until sound really arrives.
  ///
  /// The phone reports "recording" even when it could not start, and used to
  /// be taken at its word: the timer ran for an hour over an empty file.
  /// One more try, because a microphone just let go of by another app is
  /// sometimes not ready the first time.
  Future<void> _listen(_Session s) async {
    for (var attempt = 1; ; attempt++) {
      try {
        await _openOnce(s);
        return;
      } catch (e) {
        await _closeMic();
        if (attempt >= 2 || !_current(s) || s.paused) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  Future<void> _openOnce(_Session s) async {
    final heard = Completer<void>();
    heard.future.ignore();
    s.heard = heard;
    await _mic.open(
      onAudio: (audio) => _onAudio(s, audio),
      onTrouble: (error) {
        if (!heard.isCompleted) {
          heard.completeError(error);
        } else {
          _onLost(s, error);
        }
      },
    );
    await heard.future.timeout(timings.firstSound);
    s.listening = true;
    s.lastSound = _clock();
    _setTrouble(s, MicTrouble.none);
  }

  void _onAudio(_Session s, Uint8List audio) {
    if (!identical(_session, s) || s.closed) return;
    s.part.add(audio);
    s.lastSound = _clock();
    final heard = s.heard;
    if (heard != null && !heard.isCompleted) heard.complete();
    if (s.part.length >= s.partLength) _nextPart(s);
  }

  void _onLost(_Session s, Object error) {
    debugPrint('AudioRecorderService: the microphone failed: $error');
    if (_current(s) && !s.paused && !s.recovering) unawaited(_recover(s));
  }

  /// The microphone went quiet or failed. Keep asking for it back until it
  /// comes, or the recording is stopped or paused.
  Future<void> _recover(_Session s) async {
    if (s.recovering) return;
    s.recovering = true;
    s.listening = false;
    var attempt = 0;
    try {
      while (_current(s) && !s.paused) {
        try {
          await _inTurn(() async {
            if (!_current(s) || s.paused) return;
            await _closeMic();
            await _openOnce(s);
          });
          return;
        } catch (e) {
          debugPrint('AudioRecorderService: microphone still away: $e');
          await _inTurn(_closeMic);
          _setTrouble(s, MicTrouble.lost);
          final waits = timings.retryWaits;
          await Future<void>.delayed(
            waits[math.min(attempt, waits.length - 1)],
          );
          attempt++;
        }
      }
    } finally {
      s.recovering = false;
    }
  }

  void _onTick(_Session s) {
    if (!_current(s)) return;
    s.ticks++;
    unawaited(_save(s, surely: s.ticks % timings.surelyEvery == 0));
    if (s.paused) return;

    if (s.listening &&
        !s.recovering &&
        _clock() - s.lastSound > timings.quiet) {
      unawaited(_recover(s));
    }
    if (s.ticks % timings.roomEvery == 0) unawaited(_checkRoom(s));
    if (s.ticks % timings.noticeEvery == 0) _showNotice(s);
    _checkLimit(s);
  }

  void _onMeter(_Session s) {
    if (!_current(s)) return;
    s.meterTicks++;
    // Off screen there is nobody to watch the meter: once a second is enough
    // to notice silence.
    if (!_onScreen() && s.meterTicks % 10 != 0) return;
    _emit(TimeNews(total: s.total, partIndex: s.part.index));
    if (s.paused || !s.listening || s.measuring) return;

    s.measuring = true;
    _mic
        .level()
        .then((db) => _heardLevel(s, db))
        .catchError((Object e) => debugPrint('AudioRecorderService: $e'))
        .whenComplete(() => s.measuring = false);
  }

  void _heardLevel(_Session s, double db) {
    if (!_current(s) || s.paused) return;
    if (db <= Microphone.silence) {
      final since = s.silentSince ??= _clock();
      if (_clock() - since >= timings.silentFor) {
        _setTrouble(s, MicTrouble.silent);
      }
    } else {
      s.silentSince = null;
      if (s.trouble == MicTrouble.silent) _setTrouble(s, MicTrouble.none);
    }
    _emit(LevelNews(((db + 60) / 60).clamp(0.0, 1.0)));
  }

  void _setTrouble(_Session s, MicTrouble trouble) {
    if (s.trouble == trouble) return;
    s.trouble = trouble;
    _emit(TroubleNews(trouble));
    _showNotice(s);
  }

  void _showNotice(_Session s) => unawaited(
    _keepAlive.show(
      title: s.title,
      elapsed: s.total,
      paused: s.paused,
      trouble: s.trouble,
    ),
  );

  Future<void> _save(_Session s, {bool surely = false}) async {
    try {
      await s.part.save(surely: surely);
      s.writeFailures = 0;
    } catch (e) {
      s.writeFailures++;
      debugPrint('AudioRecorderService: could not write: $e');
      // The sound waits in memory meanwhile, so a moment's trouble loses
      // nothing. A phone that is full, or keeps failing, has to stop.
      if (_isFull(e) || s.writeFailures >= 5) {
        _mustStop(s, StopReason.storageFull);
      }
    }
  }

  Future<void> _checkRoom(_Session s) async {
    try {
      final room = await _storage.checkStorage();
      if (room.level == StorageLevel.full) _mustStop(s, StopReason.storageFull);
    } catch (e) {
      debugPrint('AudioRecorderService: could not check the room: $e');
    }
  }

  void _checkLimit(_Session s) {
    final total = s.total;
    if (!s.warned && total >= AppConstants.maxRecordingWarningAt) {
      s.warned = true;
      _emit(const NearLimitNews());
    }
    if (total >= AppConstants.maxRecordingDuration) {
      _mustStop(s, StopReason.tooLong);
    }
  }

  /// Whoever started the recording stops it, so that it is saved exactly as
  /// if Stop had been pressed.
  void _mustStop(_Session s, StopReason reason) {
    if (s.stopAsked || !_current(s)) return;
    s.stopAsked = true;
    _emit(MustStopNews(reason));
  }

  static bool _isFull(Object e) =>
      e is FileSystemException &&
      (e.osError?.errorCode == 28 || // ENOSPC
          e.osError?.errorCode == 112 || // ERROR_DISK_FULL
          (e.osError?.message.toLowerCase().contains('no space') ?? false));

  /// Start the next part without stopping the microphone, so not a word
  /// falls between the two.
  void _nextPart(_Session s) {
    final done = s.part;
    s.kept += done.length;
    s.part = _newPart(s, done.index + 1);
    _finish(s, done);
  }

  AudioPart _newPart(_Session s, int index) => AudioPart(
    index: index,
    file: File(p.join(s.folder.path, AudioFiles.rawName(index))),
    rate: AppConstants.audioSampleRate,
  );

  void _finish(_Session s, AudioPart part) {
    Future<void> work() async {
      try {
        await part.close();
      } catch (e) {
        // Whatever reached the file is still worth keeping.
        debugPrint('AudioRecorderService: part ${part.index} not closed: $e');
      }
      final saved = await _files.finish(part.file, index: part.index);
      if (saved == null) {
        await _discard(part);
        return;
      }
      s.saved.add(saved);
      _emit(PartNews(saved));
    }

    s.finishing.add(
      work().catchError(
        (Object e) => debugPrint('AudioRecorderService: part failed: $e'),
      ),
    );
  }

  Future<void> _discard(AudioPart part) async {
    try {
      await part.close();
      if (await part.file.exists() && await part.file.length() == 0) {
        await part.file.delete();
      }
    } catch (e) {
      debugPrint('AudioRecorderService: could not remove an empty part: $e');
    }
  }

  void _stopWaiting(_Session s) {
    final heard = s.heard;
    if (heard != null && !heard.isCompleted) {
      heard.completeError(StateError('stopped'));
    }
  }

  Future<void> _closeMic() async {
    try {
      await _mic.close();
    } catch (e) {
      debugPrint('AudioRecorderService: microphone did not close: $e');
    }
  }

  Future<T> _inTurn<T>(Future<T> Function() work) {
    final turn = _micTurn.then((_) => work());
    _micTurn = turn.then<void>((_) {}, onError: (_) {});
    return turn;
  }

  bool _current(_Session s) => identical(_session, s) && !s.ending;

  void _emit(RecorderNews news) {
    if (!_news.isClosed) _news.add(news);
  }

  /// What to say when there is no room to record.
  ///
  /// Checks whether any of it can be had back before saying so, because
  /// pointing somebody at an empty screen is worse than saying nothing.
  Future<String> _noSpaceMessage() async {
    try {
      final freeable = await const AudioCleanupService().freeable();
      final bytes = freeable.fold<int>(0, (sum, l) => sum + l.bytes);
      if (bytes > 0) {
        return 'Not enough space to record. '
            '${AudioCleanupService.size(bytes)} of old lecture audio can go '
            'in Settings → Free up space — your notes are kept.';
      }
    } catch (_) {
      // Fall through to the plain message rather than fail to say anything.
    }
    return 'Not enough space on your phone to record. Free up some space '
        '(videos, photos or apps you no longer use) and try again.';
  }

  Future<void> dispose() async {
    final s = _session;
    if (s != null) await stopRecording();
    await _news.close();
  }
}

/// One recording, from start to stop. Kept apart so that nothing late from
/// one recording can ever reach the next.
class _Session {
  _Session({
    required this.id,
    required this.folder,
    required this.title,
    required this.partLength,
  });

  final String id;
  final Directory folder;
  final String title;
  final Duration partLength;

  late AudioPart part;
  final saved = <SavedPart>[];
  final finishing = <Future<void>>[];
  final result = Completer<RecordingResult>();

  /// How much sound the finished parts hold.
  Duration kept = Duration.zero;
  Duration get total => kept + part.length;

  bool paused = false;
  bool ending = false;
  bool closed = false;
  bool listening = false;
  bool recovering = false;
  bool measuring = false;
  bool warned = false;
  bool stopAsked = false;

  MicTrouble trouble = MicTrouble.none;
  Completer<void>? heard;
  Duration lastSound = Duration.zero;
  Duration? silentSince;
  int ticks = 0;
  int meterTicks = 0;
  int writeFailures = 0;
  Timer? tick;
  Timer? meter;
}
