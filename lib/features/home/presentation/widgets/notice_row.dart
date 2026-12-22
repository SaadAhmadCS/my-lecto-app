import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/motion.dart';
import '../../../class_space/data/class_posts_dao.dart';
import 'inbox_sheet.dart';

/// One thing a CR said, on Home.
class NoticeRow extends StatelessWidget {
  const NoticeRow({super.key, required this.post, required this.onTap});

  final ClassPost post;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final off = post.kind == 'cancelled';
    final tint = off ? AppColors.errorBg : AppColors.tintLavender;
    final ink = off ? AppColors.error : AppColors.inkLavender;

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () {
          Feel.tap();
          onTap();
        },
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(noticeIcon(post), size: 20, color: ink),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      post.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        height: 1.3,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      noticeLine(post),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Said when a box could not be ticked: the notes it was in were replaced, or
/// the CR took the announcement down.
void sayNotTicked(BuildContext context) => ScaffoldMessenger.of(context)
  ..clearSnackBars()
  ..showSnackBar(
    const SnackBar(
      content: Text(
        'Couldn\'t update that one. It may have been changed or taken down.',
      ),
    ),
  );
