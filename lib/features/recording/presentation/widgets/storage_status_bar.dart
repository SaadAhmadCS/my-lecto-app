import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';

/// The room left on the phone, and how many photos of the board there are.
///
/// There is no connectivity indicator: recording never needs the internet.
class StorageStatusBar extends StatelessWidget {
  final int availableMB;
  final bool isStorageLow;

  /// "Room for about 40 min more", when it is low.
  final String? roomLeft;
  final int photos;

  const StorageStatusBar({
    super.key,
    required this.availableMB,
    required this.isStorageLow,
    this.roomLeft,
    this.photos = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: isStorageLow
            ? AppColors.warningBg
            : AppColors.darkSurface.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isStorageLow
              ? AppColors.warning.withValues(alpha: 0.3)
              : AppColors.textTertiaryDark.withValues(alpha: 0.1),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: _buildIndicator(
              icon: Icons.storage_rounded,
              label: roomLeft ?? _formatStorage(),
              color: isStorageLow
                  ? AppColors.warning
                  : AppColors.textSecondaryDark,
            ),
          ),
          Container(
            height: 16,
            width: 1,
            margin: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            color: AppColors.textTertiaryDark.withValues(alpha: 0.2),
          ),
          _buildIndicator(
            icon: Icons.photo_camera_outlined,
            label: photos == 0
                ? 'No photos yet'
                : '$photos photo${photos == 1 ? '' : 's'}',
            color: AppColors.textSecondaryDark,
          ),
        ],
      ),
    );
  }

  Widget _buildIndicator({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ),
      ],
    );
  }

  String _formatStorage() {
    if (availableMB < 0) return 'Space: checking';
    if (availableMB >= 1024) {
      return '${(availableMB / 1024).toStringAsFixed(1)} GB free';
    }
    return '$availableMB MB free';
  }
}
