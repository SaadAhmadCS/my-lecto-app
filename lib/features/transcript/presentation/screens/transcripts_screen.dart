import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/errors/error_messages.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../../../../core/ui/motion.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/local_changes.dart';
import '../../../recording/data/local/recording_dao.dart';
import '../../../recording/data/local/recording_feed.dart';
import '../../../recording/data/services/recording_deletion_service.dart';
import '../../../../shared/widgets/recording_card.dart';

/// Every recording on this device, with sorting and a filter for the ones
/// still waiting to be sent to your AI app.
class TranscriptsScreen extends StatefulWidget {
  const TranscriptsScreen({super.key});

  @override
  State<TranscriptsScreen> createState() => _TranscriptsScreenState();
}

class _TranscriptsScreenState extends State<TranscriptsScreen>
    with ReloadsOnChange {
  late final RecordingFeed _feed = context.read<RecordingFeed>();
  late final RecordingDeletionService _deleter = RecordingDeletionService(
    dao: context.read<RecordingDao>(),
  );
  List<Map<String, dynamic>> _recordings = [];
  RecordingSort _sort = RecordingSort.date;
  bool _isLoading = true;
  String? _error;

  /// Show only recordings still waiting to be sent to the student's own AI.
  ///
  /// Once someone has a term's worth of lectures, the handful that still need
  /// them is what they actually came to the list for.
  bool _onlyAwaiting = false;

  static bool _isAwaiting(Map<String, dynamic> recording) =>
      recording['processingStatus'] == RecordingFeed.awaitingNotes;

  int get _awaitingCount => _recordings.where(_isAwaiting).length;

  /// The filter only counts while something matches it. Sending the last one
  /// to your AI used to leave a blank list with no chips left to undo it.
  bool get _filtering => _onlyAwaiting && _awaitingCount > 0;

  List<Map<String, dynamic>> get _visibleRecordings =>
      _filtering ? _recordings.where(_isAwaiting).toList() : _recordings;

  @override
  void initState() {
    super.initState();
    _loadRecordings();
  }

  /// A lecture deleted, renamed or given notes on its own page, or one that
  /// arrived from the class, is shown as it is now when you come back. This
  /// list used to be read once, so a deleted lecture stayed on it and opened
  /// as an empty page.
  @override
  Future<void> reload() => _loadRecordings(quietly: true);

  Future<void> _loadRecordings({bool quietly = false}) async {
    if (!quietly) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final recordings = await _feed.list();

      if (!mounted) return;
      setState(() {
        _recordings = _sort.apply(recordings);
        _isLoading = false;
        _error = null;
      });
    } catch (e) {
      // A list already on screen stays there; one failed re-read is not worth
      // replacing it with an error.
      if (!mounted || (quietly && _recordings.isNotEmpty)) return;
      setState(() {
        _error = ErrorMessages.from(e);
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Transcripts',
          style: Theme.of(
            context,
          ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        actions: [
          RecordingSortButton(
            value: _sort,
            onChanged: (sort) => setState(() {
              _sort = sort;
              _recordings = sort.apply(_recordings);
            }),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 130),
        children: const [
          Skeleton(width: 190, height: 34, radius: 12),
          SizedBox(height: 10),
          Skeleton(width: 240, height: 16),
          SizedBox(height: 22),
          Skeleton(height: 96, radius: 20),
          SizedBox(height: 12),
          Skeleton(height: 96, radius: 20),
          SizedBox(height: 12),
          Skeleton(height: 96, radius: 20),
        ],
      );
    }

    if (_error != null) {
      return _buildErrorState();
    }

    if (_recordings.isEmpty) {
      return _buildEmptyState();
    }

    return Column(
      children: [
        if (_awaitingCount > 0) _buildFilterBar(),
        Expanded(child: _buildList()),
      ],
    );
  }

  /// Only shown when something is actually waiting, so the list stays plain
  /// for anyone not using their own AI app.
  Widget _buildFilterBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.base,
        AppSpacing.sm,
        AppSpacing.base,
        0,
      ),
      // Wraps rather than runs off the edge: with large text, or on a small
      // phone, the two chips do not fit on one line.
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: [
          ChoiceChip(
            label: const Text('All'),
            selected: !_filtering,
            selectedColor: AppColors.primary,
            onSelected: (_) => setState(() => _onlyAwaiting = false),
          ),
          ChoiceChip(
            // No avatar: a selected chip already draws a checkmark there, and
            // the two icons collide.
            label: Text('Needs your AI · $_awaitingCount'),
            selected: _filtering,
            selectedColor: AppColors.primary,
            onSelected: (_) => setState(() => _onlyAwaiting = true),
          ),
        ],
      ),
    );
  }

  Widget _buildList() {
    final visible = _visibleRecordings;

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _loadRecordings,
      child: ListView.separated(
        // Room under the last card for the dock that floats over the tabs.
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.base,
          AppSpacing.base,
          AppSpacing.base,
          130,
        ),
        itemCount: visible.length,
        separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
        itemBuilder: (context, index) {
          final recording = visible[index];
          final id = recording['id'] as String;
          return Dismissible(
            key: Key(id),
            direction: DismissDirection.endToStart,
            background: Container(
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: AppSpacing.xl),
              decoration: BoxDecoration(
                color: AppColors.error,
                borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
              ),
              child: const Icon(
                Icons.delete_outline_rounded,
                color: Colors.white,
              ),
            ),
            // Deleted here, before the card is let go. Deleting after it had
            // gone left an invisible gap in the list whenever the delete
            // failed, and a lecture that was still there but not shown.
            confirmDismiss: (direction) async {
              final messenger = ScaffoldMessenger.of(context);
              final sure = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  backgroundColor: AppColors.darkSurface,
                  title: const Text('Delete Recording'),
                  // This device holds the only copy there is.
                  content: const Text(
                    'Delete this recording? The audio and notes are only on '
                    'this device, so this cannot be undone.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.error,
                      ),
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              );
              if (sure != true) return false;
              try {
                // Removes the rows, the audio on disk and any merged copy.
                await _deleter.delete(id);
                messenger.showSnackBar(
                  const SnackBar(content: Text('Recording deleted')),
                );
                return true;
              } catch (e) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      ErrorMessages.from(e, action: 'delete the recording'),
                    ),
                  ),
                );
                return false;
              }
            },
            onDismissed: (direction) => setState(() {
              // Remove by id: with a filter on, the visible index is not the
              // index into _recordings.
              _recordings.removeWhere((r) => r['id'] == id);
            }),
            child: RecordingCard(
              recording: recording,
              onTap: () => _navigateToDetail(recording),
            ),
          );
        },
      ),
    );
  }

  void _navigateToDetail(Map<String, dynamic> recording) {
    final id = recording['id'] as String;
    final title = recording['title'] as String? ?? 'Recording';
    context.push('/recording/$id?title=${Uri.encodeComponent(title)}');
  }

  Widget _buildEmptyState() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 130),
      children: const [
        EmptyState(
          illustration: 'assets/images/home_record.svg',
          tint: AppColors.tintCoral,
          title: 'No lectures yet',
          body:
              'Every lecture you record lands here, newest first — with '
              'whether it still needs your AI.',
        ),
      ],
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.wifi_off_rounded,
              size: 48,
              color: AppColors.textTertiaryDark,
            ),
            const SizedBox(height: AppSpacing.base),
            Text(
              'Could not load recordings',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              _error ?? ErrorMessages.generic,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: AppColors.textSecondaryDark,
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            OutlinedButton.icon(
              onPressed: _loadRecordings,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
