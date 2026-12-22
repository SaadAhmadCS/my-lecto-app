import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../../../core/services/notes_parser.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import 'structured_notes_view.dart';

/// What to do with a reply that was pasted.
enum PasteChoice {
  /// The lecture had no notes. Now it does.
  save,

  /// Put it after the notes that are there.
  add,

  /// Put it in place of the notes that are there.
  replace,
}

/// Shows what is about to be saved, before it is saved.
///
/// Pasting used to commit straight from the clipboard, so a stray tap could
/// silently replace a lecture's notes with whatever happened to be copied.
/// This renders the parsed result with the same widget the Notes tab uses, so
/// what you review is exactly what you get.
///
/// When the lecture has notes already it asks what to do about them. The app
/// used to work it out from what had been pasted since the screen was opened,
/// and Android closes this app while the AI app is busy: the second half of a
/// long lecture came back to a screen that remembered nothing, and replaced
/// the first half.
class PasteNotesSheet extends StatelessWidget {
  final ParsedNotes notes;
  final MarkdownStyleSheet markdownStyle;

  /// There are notes already, and these can go after them or instead of them.
  final bool hasNotes;

  /// Which of the two is offered first.
  final bool suggestAdding;

  const PasteNotesSheet({
    super.key,
    required this.notes,
    required this.markdownStyle,
    this.hasNotes = false,
    this.suggestAdding = false,
  });

  /// Null when they backed out, by the button or by tapping outside.
  static Future<PasteChoice?> show(
    BuildContext context, {
    required ParsedNotes notes,
    required MarkdownStyleSheet markdownStyle,
    bool hasNotes = false,
    bool suggestAdding = false,
  }) => showModalBottomSheet<PasteChoice>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => PasteNotesSheet(
      notes: notes,
      markdownStyle: markdownStyle,
      hasNotes: hasNotes,
      suggestAdding: suggestAdding,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.85,
      child: Column(
        children: [
          const SizedBox(height: AppSpacing.sm),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.borderStrong,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              AppSpacing.base,
              AppSpacing.xl,
              AppSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Review notes',
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  _summaryLine(),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.textTertiaryDark,
                  ),
                ),
              ],
            ),
          ),
          if (!notes.isStructured) _warning(context, _unstructuredWarning),
          if (hasNotes)
            _warning(
              context,
              'This lecture has notes already. Is this more of them, or a '
              'better version?',
              isProblem: false,
            ),
          const Divider(height: AppSpacing.base),
          Expanded(
            child: StructuredNotesView(
              notes: notes,
              markdownStyle: markdownStyle,
              // Ticking a box before the notes are saved would be lost.
              onToggleTask: null,
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                AppSpacing.sm,
                AppSpacing.xl,
                AppSpacing.base,
              ),
              child: hasNotes ? _addOrReplace(context) : _save(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _save(BuildContext context) => Row(
    children: [
      Expanded(child: _quiet(context, 'Discard', null)),
      const SizedBox(width: AppSpacing.md),
      Expanded(child: _main(context, 'Save notes', PasteChoice.save)),
    ],
  );

  Widget _addOrReplace(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (suggestAdding) ...[
        _main(context, 'Add to the notes', PasteChoice.add),
        const SizedBox(height: AppSpacing.sm),
        _quiet(context, 'Replace the notes', PasteChoice.replace),
      ] else ...[
        _main(context, 'Replace the notes', PasteChoice.replace),
        const SizedBox(height: AppSpacing.sm),
        _quiet(context, 'Add to the notes', PasteChoice.add),
      ],
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Discard'),
      ),
    ],
  );

  static Widget _main(BuildContext context, String label, PasteChoice choice) =>
      FilledButton(
        onPressed: () => Navigator.of(context).pop(choice),
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        ),
        child: Text(label),
      );

  static Widget _quiet(
    BuildContext context,
    String label,
    PasteChoice? choice,
  ) => OutlinedButton(
    onPressed: () => Navigator.of(context).pop(choice),
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
    ),
    child: Text(label),
  );

  static const _unstructuredWarning =
      'This does not look like lecture notes. It will be saved as plain text.';

  /// What the parser found, so problems are obvious before saving.
  String _summaryLine() {
    if (!notes.isStructured) {
      final words = notes.rawMarkdown.trim().split(RegExp(r'\s+')).length;
      return '$words words · no sections recognised';
    }

    final parts = <String>[
      if (notes.important.isNotEmpty)
        _count(notes.important.length, 'must-know'),
      if (notes.summary != null) 'summary',
      if (notes.assignments.isNotEmpty)
        _count(notes.assignments.length, 'assignment'),
      if (notes.quizzes.isNotEmpty)
        notes.quizzes.length == 1
            ? '1 quiz'
            : '${notes.quizzes.length} quizzes',
      if (notes.examHints.isNotEmpty)
        _count(notes.examHints.length, 'exam hint'),
      if (notes.studyGuide != null)
        '${notes.studyGuide!.trim().split(RegExp(r'\s+')).length}-word '
            'study guide',
      if (notes.concepts.isNotEmpty) _count(notes.concepts.length, 'concept'),
      if (notes.tasks.isNotEmpty) _count(notes.tasks.length, 'task'),
      if (notes.deadlines.isNotEmpty)
        _count(notes.deadlines.length, 'other date'),
      if (notes.hasTranscript) 'transcript',
    ];
    return 'Found ${parts.join(' · ')}';
  }

  static String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

  /// A note above the preview. [isProblem] colours it as a warning; a plain
  /// one just says what saving will do.
  Widget _warning(
    BuildContext context,
    String message, {
    bool isProblem = true,
  }) {
    final color = isProblem ? AppColors.warning : AppColors.textSecondary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        0,
        AppSpacing.xl,
        AppSpacing.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
