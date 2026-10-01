import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import 'update_checker.dart';

/// Offers the newer build, once.
///
/// Deliberately a dialog rather than a quiet badge somewhere. Nobody opens
/// Settings to look for an update, and on a sideloaded app an ignored update
/// means a known bug stays on somebody's phone all term.
///
/// It is still only offered once per version, and "Not now" is a real answer
/// — the tile in Settings keeps it available for whenever they want it.
class UpdatePrompt {
  const UpdatePrompt._();

  static Future<void> offer(BuildContext context, AppUpdate update) async {
    if (await UpdateChecker.wasDismissed(update)) return;
    if (!context.mounted) return;

    final take = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Lecto ${update.versionName} is out'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if ((update.notes ?? '').trim().isNotEmpty)
              Text(
                update.notes!.trim(),
                style: const TextStyle(fontSize: 14, height: 1.5),
              ),
            const SizedBox(height: 14),
            Text(
              'Installing over the top keeps your lectures, notes and '
              'timetable.${update.size.isEmpty ? '' : ' ${update.size} download.'}',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Get it'),
          ),
        ],
      ),
    );

    await UpdateChecker.dismiss(update);
    if (take == true) await open(update);
  }

  /// Hand the download to the browser, which is the one thing on the phone
  /// already allowed to fetch a file and pass it to the installer.
  static Future<bool> open(AppUpdate update) async {
    try {
      return await launchUrl(
        Uri.parse(update.url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }
}
