import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../data/services/audio_files.dart';

/// Lets the notes send the player to a moment — "listen to where this was
/// said" — so an announcement can be checked against the recording.
class AudioJump {
  Future<void> Function(Duration at)? _handler;
  Duration? _pending;

  /// Play from [at]. Before the audio has loaded, it starts there once ready.
  Future<void> playFrom(Duration at) async {
    final handler = _handler;
    if (handler == null) {
      _pending = at;
      return;
    }
    await handler(at);
  }
}

/// Playback bar for a recording's audio parts stored on this device
/// (ORG-012). Parts play back to back with one seek bar across the whole
/// recording. A part that will not play is left out rather than hiding the
/// rest. Renders nothing if no audio is on this device.
class RecordingAudioPlayerBar extends StatefulWidget {
  final String recordingId;
  final AudioJump? jump;

  const RecordingAudioPlayerBar({
    super.key,
    required this.recordingId,
    this.jump,
  });

  @override
  State<RecordingAudioPlayerBar> createState() =>
      _RecordingAudioPlayerBarState();
}

class _RecordingAudioPlayerBarState extends State<RecordingAudioPlayerBar> {
  final AudioPlayer _player = AudioPlayer();

  /// Start offset of each chunk within the whole recording.
  List<Duration> _chunkOffsets = const [];
  Duration _total = Duration.zero;
  bool _ready = false;
  double? _dragValueMs;

  @override
  void initState() {
    super.initState();
    widget.jump?._handler = _playFrom;
    _load();
  }

  @override
  void dispose() {
    widget.jump?._handler = null;
    _player.dispose();
    super.dispose();
  }

  Future<void> _playFrom(Duration at) async {
    if (!_ready) {
      widget.jump?._pending = at;
      return;
    }
    // A few seconds early, so the sentence is heard from its start.
    final start = at - const Duration(seconds: 3);
    await _seek(start.isNegative ? Duration.zero : start);
    await _player.play();
  }

  Future<void> _load() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final dir = Directory('${docsDir.path}/recordings/${widget.recordingId}');
      if (!await dir.exists()) return;

      // One file per part: the .m4a when there is one, otherwise the part
      // as it was recorded.
      final byIndex = <int, File>{};
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final index = AudioFiles.indexOf(entity.path);
        if (index == null) continue;
        final other = byIndex[index];
        if (other == null || AudioFiles.isRaw(other.path)) {
          byIndex[index] = entity;
        }
      }
      if (byIndex.isEmpty) return;

      // How long each lasts, to map the seek bar across them.
      final files = <File>[];
      final offsets = <Duration>[];
      var total = Duration.zero;
      for (final index in byIndex.keys.toList()..sort()) {
        final file = byIndex[index]!;
        final length = await _lengthOf(file);
        if (length == null || length <= Duration.zero) continue;
        files.add(file);
        offsets.add(total);
        total += length;
      }
      if (files.isEmpty) return;

      await _player.setAudioSource(
        ConcatenatingAudioSource(
          children: [for (final file in files) AudioSource.file(file.path)],
        ),
      );

      if (!mounted) return;
      setState(() {
        _chunkOffsets = offsets;
        _total = total;
        _ready = total > Duration.zero;
      });
      final pending = widget.jump?._pending;
      if (pending != null) {
        widget.jump?._pending = null;
        await _playFrom(pending);
      }
    } catch (e) {
      // Unplayable or missing audio — keep the bar hidden
      debugPrint('RecordingAudioPlayerBar: could not load audio: $e');
    }
  }

  /// Null when the part will not play.
  static Future<Duration?> _lengthOf(File file) async {
    // A player cannot always say how long plain AAC is; the file can.
    if (AudioFiles.isRaw(file.path)) return AudioFiles.lengthOfRaw(file);
    final probe = AudioPlayer();
    try {
      return await probe.setFilePath(file.path);
    } catch (e) {
      debugPrint('RecordingAudioPlayerBar: ${file.path} will not play: $e');
      return null;
    } finally {
      await probe.dispose();
    }
  }

  Duration _globalPosition(Duration chunkPosition) {
    final index = _player.currentIndex ?? 0;
    if (index >= _chunkOffsets.length) return chunkPosition;
    return _chunkOffsets[index] + chunkPosition;
  }

  Future<void> _seek(Duration position) async {
    var index = 0;
    for (var i = 0; i < _chunkOffsets.length; i++) {
      if (_chunkOffsets[i] <= position) index = i;
    }
    await _player.seek(position - _chunkOffsets[index], index: index);
  }

  Future<void> _togglePlay(PlayerState state) async {
    if (state.processingState == ProcessingState.completed) {
      await _player.seek(Duration.zero, index: 0);
      await _player.play();
    } else if (state.playing) {
      await _player.pause();
    } else {
      await _player.play();
    }
  }

  static String _format(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.shrink();

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.sm,
          AppSpacing.xs,
          AppSpacing.base,
          AppSpacing.xs,
        ),
        decoration: const BoxDecoration(
          color: AppColors.darkSurface,
          border: Border(top: BorderSide(color: AppColors.darkBorder)),
        ),
        child: Row(
          children: [
            StreamBuilder<PlayerState>(
              stream: _player.playerStateStream,
              builder: (context, snapshot) {
                final state = snapshot.data ?? _player.playerState;
                final isPlaying =
                    state.playing &&
                    state.processingState != ProcessingState.completed;
                return IconButton(
                  onPressed: () => _togglePlay(state),
                  tooltip: isPlaying ? 'Pause' : 'Play',
                  icon: Icon(
                    isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: AppColors.primary,
                    size: 32,
                  ),
                );
              },
            ),
            Expanded(
              child: StreamBuilder<Duration>(
                stream: _player.positionStream,
                builder: (context, snapshot) {
                  final position = _globalPosition(
                    snapshot.data ?? Duration.zero,
                  );
                  final totalMs = _total.inMilliseconds.toDouble();
                  final valueMs =
                      (_dragValueMs ?? position.inMilliseconds.toDouble())
                          .clamp(0.0, totalMs);

                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          overlayShape: SliderComponentShape.noOverlay,
                        ),
                        child: Slider(
                          value: valueMs,
                          max: totalMs,
                          activeColor: AppColors.primary,
                          inactiveColor: AppColors.darkBorder,
                          onChanged: (v) => setState(() => _dragValueMs = v),
                          onChangeEnd: (v) async {
                            await _seek(Duration(milliseconds: v.round()));
                            if (mounted) setState(() => _dragValueMs = null);
                          },
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _format(Duration(milliseconds: valueMs.round())),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: AppColors.textTertiaryDark),
                          ),
                          Text(
                            _format(_total),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: AppColors.textTertiaryDark),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
