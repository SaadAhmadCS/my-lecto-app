import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';

/// A labelled field, the shape used across every class screen.
///
/// A label above the box rather than a placeholder inside it: placeholder
/// text disappears the moment somebody starts typing, which is exactly when
/// they are most likely to have forgotten what the box wanted. On a form of
/// seven fields that is the difference between filling it in once and filling
/// it in twice.
class ClassField extends StatelessWidget {
  const ClassField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.help,
    this.lines = 1,
    this.capitals = TextCapitalization.sentences,
    this.keyboard,
    this.formatters,
    this.optional = false,
    this.onSubmit,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;

  /// One line under the box saying why it is being asked for. Used where the
  /// reason is not obvious, because a stranger asking for a roll number
  /// deserves to say what it is for.
  final String? help;

  final int lines;
  final TextCapitalization capitals;
  final TextInputType? keyboard;
  final List<TextInputFormatter>? formatters;
  final bool optional;
  final ValueChanged<String>? onSubmit;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 7),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: AppColors.textSecondary,
              ),
            ),
            if (optional)
              Text(
                '  optional',
                style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
              ),
          ],
        ),
      ),
      TextField(
        controller: controller,
        maxLines: lines,
        minLines: lines,
        textCapitalization: capitals,
        keyboardType:
            keyboard ??
            (lines > 1 ? TextInputType.multiline : TextInputType.text),
        inputFormatters: formatters,
        textInputAction: lines > 1
            ? TextInputAction.newline
            : (onSubmit == null ? TextInputAction.next : TextInputAction.done),
        onSubmitted: onSubmit,
        onChanged: onChanged,
        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: AppColors.textMuted,
          ),
          filled: true,
          fillColor: AppColors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 15,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: const BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: const BorderSide(color: AppColors.primary, width: 1.6),
          ),
        ),
      ),
      if (help != null)
        Padding(
          padding: const EdgeInsets.only(left: 4, top: 7),
          child: Text(
            help!,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.45,
              color: AppColors.textMuted,
            ),
          ),
        ),
    ],
  );
}
