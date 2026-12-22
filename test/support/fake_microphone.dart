import 'dart:async';
import 'dart:typed_data';

import 'package:my_lecto/features/recording/data/services/microphone.dart';
import 'package:my_lecto/features/recording/data/services/recording_keep_alive.dart';
import 'package:my_lecto/features/recording/data/services/recorder_news.dart';

/// One frame of AAC as the phone hands it over: a 7-byte ADTS header for
/// AAC-LC, 22.05 kHz, mono, and [payload] bytes of sound. Each lasts
/// 1024 / 22050 s, about 46 ms.
Uint8List adtsFrame({int payload = 20}) {
  final length = 7 + payload;
  return Uint8List.fromList([
    0xFF,
    0xF1, // MPEG-4, no checksum
    0x5C, // AAC-LC, 22050 Hz (index 7)
    0x40 | (length >> 11), // mono
    (length >> 3) & 0xFF,
    ((length & 7) << 5) | 0x1F,
    0xFC, // one frame
    ...List.filled(payload, 0x21),
  ]);
}

/// A microphone that does what the test says: works, is taken by another
/// app, hands over silence, or says it started and never sends a thing.
class FakeMicrophone implements Microphone {
  FakeMicrophone({this.framesPerBeat = 2});

  /// Frames sent every 5 ms. Two is about nine times faster than speech, so
  /// a test does not have to wait out a real lecture.
  int framesPerBeat;

  bool permitted = true;

  /// Opens without complaint and never sends any sound.
  bool deaf = false;

  /// The next this many opens are deaf; the one after works.
  int deafOpens = 0;

  /// Another app has it: opening fails.
  bool busy = false;

  double db = -30;
  int opens = 0;
  int closes = 0;
  int framesSent = 0;

  Timer? _beat;
  void Function(Object error)? _onTrouble;

  bool get isOpen => _beat != null;

  @override
  Future<bool> allowed() async => permitted;

  @override
  Future<void> open({
    required void Function(Uint8List audio) onAudio,
    required void Function(Object error) onTrouble,
  }) async {
    opens++;
    if (busy) throw StateError('the microphone is in use');
    _onTrouble = onTrouble;
    if (deafOpens > 0) {
      deafOpens--;
      return;
    }
    if (deaf) return;
    _beat = Timer.periodic(const Duration(milliseconds: 5), (_) {
      final audio = BytesBuilder();
      for (var i = 0; i < framesPerBeat; i++) {
        audio.add(adtsFrame());
      }
      framesSent += framesPerBeat;
      onAudio(audio.takeBytes());
    });
  }

  @override
  Future<void> close() async {
    closes++;
    _beat?.cancel();
    _beat = null;
  }

  @override
  Future<double> level() async => db;

  /// Another app takes it without a word: the sound just stops.
  void takeAway() {
    busy = true;
    _beat?.cancel();
    _beat = null;
  }

  /// The phone says the microphone failed.
  void fail() {
    _beat?.cancel();
    _beat = null;
    _onTrouble?.call(StateError('the microphone failed'));
  }

  void giveBack() => busy = false;
}

/// Records what Android would have been told, without a phone.
class FakeKeepAlive extends RecordingKeepAlive {
  FakeKeepAlive();

  final said = <String>[];
  MicTrouble lastTrouble = MicTrouble.none;
  bool lastPaused = false;

  @override
  Future<bool> start(String title) async {
    said.add('start');
    return true;
  }

  @override
  Future<void> show({
    required String title,
    required Duration elapsed,
    bool paused = false,
    MicTrouble trouble = MicTrouble.none,
  }) async {
    said.add('show');
    lastTrouble = trouble;
    lastPaused = paused;
  }

  @override
  Future<void> stop() async => said.add('stop');
}
