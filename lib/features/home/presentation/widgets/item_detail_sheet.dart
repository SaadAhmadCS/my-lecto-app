import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/motion.dart';
import '../../../../core/utils/calendar_days.dart';
import '../../../../shared/widgets/linked_text.dart';
import '../../../class_space/data/class_models.dart';
import '../../../class_space/data/class_posts_dao.dart';
import '../../data/home_digest.dart';

/// What an assignment, quiz, task or deadline actually is.
///
/// Tapping one of these used to open the lecture its notes came from. That is
/// the wrong answer to the question being asked: somebody tapping "Assignment
/// 3 — normalise the orders…" wants to read the rest of that sentence, not a
/// page of lecture notes they then have to search. And a long title is
/// exactly the case where the row truncates, so the tap and the truncation
/// point at each other.
///
/// So the tap opens this instead: the whole title, the whole of what was
/// said about it, when it is due, and where it came from. Opening the lecture
/// is still here, as a button, for the times that really is what you wanted.
class ItemDetailSheet extends StatelessWidget {
  const ItemDetailSheet._({
    required this.kind,
    required this.title,
    required this.subjectName,
    required this.subjectColor,
    this.details,
    this.dueAt,
    this.postedBy,
    this.postedAt,
    this.recordingId,
    this.recordingTitle,
    this.done,
    this.onToggle,
  });

  /// "Assignment", "Quiz", "Task" — what to call this at the top.
  final String kind;
  final String title;
  final String? subjectName;
  final String? subjectColor;
  final String? details;
  final DateTime? dueAt;

  /// The CR who announced it, when one did.
  final String? postedBy;
  final DateTime? postedAt;

  /// The lecture it came out of, when it came out of one.
  final String? recordingId;
  final String? recordingTitle;

  /// Null for something that cannot be ticked off, like a quiz date.
  final bool? done;
  final VoidCallback? onToggle;

  /// Show the detail of something on the Tasks list.
  static Future<void> showTask(
    BuildContext context, {
    required HomeTask task,
    VoidCallback? onToggle,
  }) => _show(
    context,
    ItemDetailSheet._(
      kind: task.label,
      title: task.text,
      subjectName: task.subjectName,
      subjectColor: task.subjectColor,
      details: task.details,
      dueAt: task.dueAt,
      postedBy: task.postedBy,
      // A lecture may have said it as well as the CR, so there is one to open.
      recordingId: task.recordingId,
      recordingTitle: task.recordingTitle,
      done: task.done,
      onToggle: onToggle,
    ),
  );

  /// Show the detail of something on the Quizzes or Calendar list.
  static Future<void> showUpcoming(
    BuildContext context, {
    required UpcomingItem item,
  }) => _show(
    context,
    ItemDetailSheet._(
      kind: item.label,
      title: item.title,
      subjectName: item.subjectName,
      subjectColor: item.subjectColor,
      details: item.details,
      dueAt: item.date,
      postedBy: item.postedBy,
      recordingId: item.recordingId,
      recordingTitle: item.recordingTitle,
    ),
  );

  /// Show something a CR said that is news rather than work.
  static Future<void> showNotice(
    BuildContext context, {
    required ClassPost post,
  }) => _show(
    context,
    ItemDetailSheet._(
      kind: post.label,
      title: post.title,
      subjectName: post.subjectName,
      subjectColor: post.subjectColor,
      details: post.body,
      dueAt: post.dueAt,
      postedBy: post.author,
      postedAt: post.createdAt,
    ),
  );

  static Future<void> _show(BuildContext context, ItemDetailSheet sheet) {
    Feel.select();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // On the root navigator, or the floating nav dock sits on top of it:
      // the dock is in a Stack above the page, so a sheet opened on the
      // shell's own navigator comes up underneath it and hides its last
      // button.
      useRootNavigator: true,
      builder: (_) => sheet,
    );
  }

  /// "in 3 days", "tomorrow", "2 days ago" — the thing somebody is actually
  /// working out when they look at a date.
  static String? _when(DateTime? due) {
    if (due == null) return null;
    final days = daysFromToday(due);
    return switch (days) {
      0 => 'today',
      1 => 'tomorrow',
      -1 => 'yesterday',
      < 0 => '${-days} days ago',
      _ => 'in $days days',
    };
  }

  static String _date(DateTime when) {
    const months = [
      '',
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${when.day} ${months[when.month]}';
  }

  @override
  Widget build(BuildContext context) {
    final tint = AppColors.fromHex(subjectColor);
    final soon =
        dueAt != null &&
        dueAt!.isBefore(DateTime.now().add(const Duration(days: 2)));

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.82,
      ),
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.tintCoral,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      kind.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.6,
                        color: AppColors.inkCoral,
                      ),
                    ),
                  ),
                  if (subjectName != null) ...[
                    const SizedBox(width: 10),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: tint,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        subjectName!,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),

              // The whole thing. This is the reason the sheet exists, so it
              // is never truncated and never shortened.
              LinkedText(
                title,
                style: const TextStyle(
                  fontSize: 21,
                  height: 1.35,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),

              if (dueAt != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: soon ? AppColors.tintCoral : AppColors.surfaceMuted,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.event_rounded,
                        size: 18,
                        color: soon
                            ? AppColors.inkCoral
                            : AppColors.textSecondary,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          '${_date(dueAt!)} · ${_when(dueAt)}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: soon
                                ? AppColors.inkCoral
                                : AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if ((details ?? '').trim().isNotEmpty) ...[
                const SizedBox(height: 20),
                Text(
                  'DETAILS',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                LinkedText(
                  details!.trim(),
                  style: const TextStyle(fontSize: 14.5, height: 1.6),
                ),
              ],

              const SizedBox(height: 20),
              // Where it came from, which is what makes it worth believing.
              Row(
                children: [
                  Icon(
                    postedBy != null
                        ? Icons.campaign_rounded
                        : Icons.menu_book_rounded,
                    size: 16,
                    color: AppColors.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      postedBy != null
                          ? 'Posted to your class by $postedBy'
                                '${postedAt == null ? '' : ' · ${agoFrom(postedAt!)}'}'
                          : 'From your lecture · ${recordingTitle ?? ''}',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 22),
              if (onToggle != null && done != null) ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () {
                      onToggle!();
                      Navigator.of(context).pop();
                    },
                    icon: Icon(
                      done! ? Icons.undo_rounded : Icons.check_rounded,
                      size: 19,
                    ),
                    label: Text(done! ? 'Not done after all' : 'Mark as done'),
                    style: FilledButton.styleFrom(
                      backgroundColor: done!
                          ? AppColors.surfaceMuted
                          : AppColors.primary,
                      foregroundColor: done!
                          ? AppColors.textPrimary
                          : Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // Still here, because sometimes the lecture really is what you
              // wanted — just not by default.
              if (recordingId != null && recordingId!.isNotEmpty)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      context.push(
                        '/recording/$recordingId'
                        '?title=${Uri.encodeComponent(recordingTitle ?? '')}',
                      );
                    },
                    icon: const Icon(Icons.article_outlined, size: 18),
                    label: const Text('Open the lecture'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(color: AppColors.border),
                      foregroundColor: AppColors.textPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
