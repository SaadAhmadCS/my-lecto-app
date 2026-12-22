import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'recorder_news.dart';

/// Keeps the app running while a lecture is being recorded, whatever happens to
/// its screen: phone locked, another app open, Lecto cleared from the recents.
///
/// The notification Android asks for in return says what is really going on,
/// because for most of a lecture it is the only thing on show.
class RecordingKeepAlive {
  const RecordingKeepAlive();

  static const _channel = MethodChannel('com.lecto.lecto/audio');

  /// Whether Android agreed. If not, recording still works for as long as
  /// Lecto stays on screen.
  Future<bool> start(String title) async {
    try {
      final agreed = await _channel
          .invokeMethod<bool>(
            'recordingStarted',
            notice(title: title, elapsed: Duration.zero),
          )
          .timeout(const Duration(seconds: 5));
      return agreed ?? false;
    } catch (e) {
      debugPrint('RecordingKeepAlive: could not start: $e');
      return false;
    }
  }

  Future<void> show({
    required String title,
    required Duration elapsed,
    bool paused = false,
    MicTrouble trouble = MicTrouble.none,
  }) => _tell(
    'recordingNotice',
    notice(title: title, elapsed: elapsed, paused: paused, trouble: trouble),
  );

  Future<void> stop() => _tell('recordingStopped');

  /// Whether another copy of Lecto in this process is recording right now.
  /// Asked at start-up, before finishing recordings that were cut off: one
  /// that is still being recorded must be left alone.
  Future<bool> recordingElsewhere() async {
    try {
      return await _channel
              .invokeMethod<bool>('recordingElsewhere')
              .timeout(const Duration(seconds: 5)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _tell(String method, [Map<String, Object>? what]) async {
    try {
      await _channel
          .invokeMethod<void>(method, what)
          .timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('RecordingKeepAlive: $method failed: $e');
    }
  }

  @visibleForTesting
  static Map<String, Object> notice({
    required String title,
    required Duration elapsed,
    bool paused = false,
    MicTrouble trouble = MicTrouble.none,
  }) {
    final (heading, text) = switch ((paused, trouble)) {
      (true, _) => ('Paused at ${_clock(elapsed)}', title),
      (_, MicTrouble.lost) => (
        'Lecto can’t hear the lecture',
        'Another app is using the microphone. Lecto keeps trying.',
      ),
      (_, MicTrouble.silent) => (
        'Lecto hears only silence',
        'A call or another app may have the microphone. Still recording.',
      ),
      _ => ('Recording', title),
    };
    return {
      'title': heading,
      'text': text,
      'elapsedMs': elapsed.inMilliseconds,
      'ticking': !paused && trouble != MicTrouble.lost,
    };
  }

  static String _clock(Duration d) {
    final minutes = (d.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
    return d.inHours > 0
        ? '${d.inHours}:$minutes:$seconds'
        : '$minutes:$seconds';
  }
}
