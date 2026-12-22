import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';

/// A screen with nothing on it, saying why, with the one thing to do about it.
///
/// Inside the scrolling list rather than instead of it, so pulling down works
/// here as well. "Pull down to try again" printed on a screen that cannot be
/// pulled is worse than saying nothing.
class ClassMessage extends StatelessWidget {
  const ClassMessage({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 40, 12, 0),
    child: Column(
      children: [
        Icon(icon, size: 38, color: AppColors.textMuted),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 7),
        Text(
          body,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            height: 1.55,
            color: AppColors.textSecondary,
          ),
        ),
        if (action != null) ...[
          const SizedBox(height: 20),
          OutlinedButton(
            onPressed: onAction == null
                ? null
                : () {
                    Feel.select();
                    onAction!();
                  },
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
              side: const BorderSide(color: AppColors.border),
              foregroundColor: AppColors.textPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(
              action!,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ],
    ),
  );
}

/// Ask before something that other people will notice. False unless they say
/// yes: a tap outside the box is a change of mind.
Future<bool> askFirst(
  BuildContext context, {
  required String title,
  required String body,
  required String yes,
  bool danger = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(title),
        content: Text(
          body,
          style: const TextStyle(color: AppColors.textSecondary, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: danger
                ? FilledButton.styleFrom(backgroundColor: AppColors.error)
                : null,
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;
