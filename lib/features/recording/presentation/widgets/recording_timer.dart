import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/ui/motion.dart';
import '../../data/services/recorder_news.dart';

/// How much of this lecture has been recorded, and whether it is being heard.
///
/// The count is the thing a student glances at from across the desk, so it is
/// large and evenly spaced. It is the sound actually recorded: if the
/// microphone goes, the count stops, and the line under it says why.
class RecordingTimer extends StatefulWidget {
  final Duration totalDuration;
  final bool isPaused;
  final MicTrouble trouble;

  const RecordingTimer({
    super.key,
    required this.totalDuration,
    this.isPaused = false,
    this.trouble = MicTrouble.none,
  });

  @override
  State<RecordingTimer> createState() => _RecordingTimerState();
}

class _RecordingTimerState extends State<RecordingTimer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.totalDuration;
    final hours = total.inHours.toString().padLeft(2, '0');
    final minutes = (total.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (total.inSeconds % 60).toString().padLeft(2, '0');

    final lost = !widget.isPaused && widget.trouble == MicTrouble.lost;
    final stateColor = widget.isPaused
        ? AppColors.warning
        : lost
        ? AppColors.warning
        : AppColors.recordingRed;

    final (note, noteColor) = widget.isPaused
        ? ('Nothing is recorded until you resume', AppColors.textTertiaryDark)
        : switch (widget.trouble) {
            MicTrouble.lost => (
              'Can’t hear the lecture: another app has the microphone. '
                  'Lecto keeps trying.',
              AppColors.warning,
            ),
            MicTrouble.silent => (
              'Only silence is coming in. In a call? The lecture is not '
                  'being heard until it ends.',
              AppColors.warning,
            ),
            MicTrouble.none => (
              'Saved on your phone as it records',
              AppColors.textTertiaryDark,
            ),
          };

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // The live state, above the number it belongs to.
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeTransition(
              opacity: widget.isPaused || lost
                  ? const AlwaysStoppedAnimation(1.0)
                  : Tween<double>(begin: 0.35, end: 1).animate(_pulse),
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: stateColor,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              widget.isPaused
                  ? 'PAUSED'
                  : lost
                  ? 'WAITING FOR THE MICROPHONE'
                  : 'RECORDING',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.6,
                color: stateColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        AnimatedDefaultTextStyle(
          duration: Motion.base,
          style: TextStyle(
            fontFeatures: const [FontFeature.tabularFigures()],
            fontSize: 56,
            height: 1,
            fontWeight: FontWeight.w300,
            letterSpacing: 2,
            color: widget.isPaused || lost
                ? AppColors.textSecondaryDark
                : AppColors.textPrimaryDark,
          ),
          child: Text('$hours:$minutes:$seconds'),
        ),
        const SizedBox(height: AppSpacing.base),
        SizedBox(
          width: 280,
          child: Text(
            note,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: noteColor,
            ),
          ),
        ),
      ],
    );
  }
}
