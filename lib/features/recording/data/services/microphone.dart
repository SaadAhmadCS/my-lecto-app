import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import '../../../../core/constants/app_constants.dart';

/// The phone's microphone, as the recorder needs it.
///
/// An interface so that a test can be a phone call, another app taking the
/// microphone, or a microphone that says it started and did not.
abstract interface class Microphone {
  /// Whether Lecto may use it. Never asks.
  Future<bool> allowed();

  /// Start listening. [onAudio] gets each piece of sound as soon as it is
  /// ready; [onTrouble] is told if the phone gives up later.
  Future<void> open({
    required void Function(Uint8List audio) onAudio,
    required void Function(Object error) onTrouble,
  });

  /// Stop listening. Safe to call when it is not open.
  Future<void> close();

  /// How loud it is now, from [silence] to 0.
  Future<double> level();

  /// What a microphone that hears nothing at all reports. A quiet room is far
  /// louder than this: it means the phone is handing over zeros, which is what
  /// it does during a call, or when the microphone is switched off in the
  /// quick settings.
  static const double silence = -160;
}

/// The real one.
class PhoneMicrophone implements Microphone {
  PhoneMicrophone();

  // Longer than any phone needs, and there so that one which never answers
  // cannot leave somebody looking at a spinner through a lecture.
  static const _patience = Duration(seconds: 8);

  static const _settings = RecordConfig(
    // Plain AAC in a stream, so every second is saved as it is spoken.
    encoder: AudioEncoder.aacLc,
    sampleRate: AppConstants.audioSampleRate,
    bitRate: AppConstants.audioBitRate,
    numChannels: 1,
    // A call, or a video in another app, used to pause the recording for good
    // while the timer went on. Now it simply carries on: the phone gives
    // silence during a call and sound again after it.
    audioInterruption: AudioInterruptionMode.none,
    // The phone on the desk, never the earbuds in a pocket. Waiting for a
    // headset to answer could also stop a recording from ever starting.
    androidConfig: AndroidRecordConfig(
      manageBluetooth: false,
      audioSource: AndroidAudioSource.mic,
    ),
  );

  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _sound;

  @override
  Future<bool> allowed() async {
    final recorder = _recorder ?? AudioRecorder();
    try {
      return await recorder.hasPermission(request: false).timeout(_patience);
    } finally {
      if (!identical(recorder, _recorder)) unawaited(_dispose(recorder));
    }
  }

  @override
  Future<void> open({
    required void Function(Uint8List audio) onAudio,
    required void Function(Object error) onTrouble,
  }) async {
    await close();
    // A new one every time: one that got stuck stays stuck.
    final recorder = _recorder = AudioRecorder();
    final sound = await recorder.startStream(_settings).timeout(_patience);
    _sound = sound.listen(
      onAudio,
      onError: onTrouble,
      // Ending without being asked to is the phone giving up on it.
      onDone: () {
        if (identical(_recorder, recorder)) {
          onTrouble(StateError('the microphone stopped by itself'));
        }
      },
    );
  }

  @override
  Future<void> close() async {
    final recorder = _recorder;
    if (recorder == null) return;
    _recorder = null;
    try {
      await recorder.stop().timeout(_patience);
    } catch (e) {
      debugPrint('Microphone: did not stop cleanly: $e');
    }
    await _sound?.cancel();
    _sound = null;
    unawaited(_dispose(recorder));
  }

  @override
  Future<double> level() async {
    final recorder = _recorder;
    if (recorder == null) return Microphone.silence;
    final amplitude = await recorder.getAmplitude().timeout(_patience);
    return amplitude.current;
  }

  static Future<void> _dispose(AudioRecorder recorder) async {
    try {
      await recorder.dispose().timeout(_patience);
    } catch (e) {
      debugPrint('Microphone: could not let go of a recorder: $e');
    }
  }
}
