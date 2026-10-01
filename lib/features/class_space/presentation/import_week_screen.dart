import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/services/ai_share_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../../timetable/services/timetable_import.dart';
import '../data/class_admin_repo.dart';
import '../data/class_server.dart';

/// Setting up a whole class from a photo of the timetable.
///
/// The CR has the timetable as a picture on their phone. Typing six courses
/// and thirteen classes into a form is the kind of job that gets started and
/// not finished — and then forty students get no reminders because their CR
/// ran out of patience on a Tuesday.
///
/// So this is the same three steps the app already asks a student for when
/// they import their own timetable: pick the picture, send it to your AI with
/// the instructions, paste the reply. The difference is only where it lands.
class ImportWeekScreen extends StatefulWidget {
  const ImportWeekScreen({
    super.key,
    required this.classId,
    required this.className,
  });

  final String classId;
  final String className;

  @override
  State<ImportWeekScreen> createState() => _ImportWeekScreenState();
}

class _ImportWeekScreenState extends State<ImportWeekScreen> {
  static const _repo = ClassAdminRepo();
  static const _days = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  XFile? _picture;
  bool _shared = false;
  TimetableParse? _parse;
  bool _saving = false;
  String? _error;

  static String _time(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    final suffix = h < 12 ? 'am' : 'pm';
    final hour = h % 12 == 0 ? 12 : h % 12;
    return m == 0
        ? '$hour$suffix'
        : '$hour:${m.toString().padLeft(2, '0')}$suffix';
  }

  Future<void> _pick() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 92,
      );
      if (picked != null && mounted) {
        setState(() {
          _picture = picked;
          _shared = false;
          _error = null;
        });
      }
    } catch (e) {
      _say('Could not open your photos.');
    }
  }

  Future<void> _share() async {
    final picture = _picture;
    if (picture == null) return;
    try {
      final prompt = await AiShareService.writePromptFile(
        TimetableImport.prompt,
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(picture.path),
            XFile(prompt.path, mimeType: 'text/plain'),
          ],
          text: TimetableImport.prompt,
        ),
      );
      if (mounted) setState(() => _shared = true);
    } catch (e) {
      _say('Could not share the picture.');
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      _say('Nothing copied yet. Copy your AI\'s whole reply first.');
      return;
    }
    final parse = TimetableImport.parse(text);
    if (parse.isEmpty) {
      _say('That did not look like a timetable. Copy the whole reply.');
      return;
    }
    Feel.done();
    if (mounted) setState(() => _parse = parse);
  }

  Future<void> _save() async {
    final parse = _parse;
    if (parse == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final done = await _repo.importWeek(
        classId: widget.classId,
        week: parse.classes,
      );
      Feel.done();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${done.subjects} ${done.subjects == 1 ? 'subject' : 'subjects'} '
            'added · ${done.classes} '
            '${done.classes == 1 ? 'class' : 'classes'} a week',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    appBar: AppBar(title: Text(widget.className)),
    body: _parse == null ? _steps() : _review(_parse!),
  );

  Widget _steps() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
    children: [
      const PageTitle(
        title: 'Import your timetable',
        subtitle: 'From a photo, the way you do your lectures',
      ),
      const SizedBox(height: 20),

      _Step(
        number: 1,
        title: 'Pick the timetable',
        body: 'A screenshot or a photo of the printed one.',
        done: _picture != null,
        action: _picture == null ? 'Choose' : 'Change',
        onTap: _pick,
      ),
      _Step(
        number: 2,
        title: 'Send it to your AI',
        body:
            'It opens your AI app with the picture and the instructions. '
            'Then copy its whole reply.',
        done: _shared,
        action: 'Send',
        onTap: _picture == null ? null : _share,
      ),
      _Step(
        number: 3,
        title: 'Paste it back',
        body: 'Nothing is saved until you have seen what it read.',
        done: false,
        action: 'Paste',
        onTap: _shared ? _paste : null,
        last: true,
      ),

      const SizedBox(height: 26),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.primary.withValues(alpha: 0.22)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.groups_rounded, size: 17, color: AppColors.primary),
                const SizedBox(width: 8),
                Text(
                  'This becomes everyone\'s timetable',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Every subject it finds is added to your class, with its '
              'classes and rooms. Students pick the ones they take, and the '
              'times arrive with them.',
              style: TextStyle(fontSize: 13, height: 1.55),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _review(TimetableParse parse) {
    // Grouped the way it will be saved, so what is reviewed is what happens.
    final byName = <String, List<ImportedClass>>{};
    for (final c in parse.classes) {
      final name = c.isLab ? '${c.subject} Lab' : c.subject;
      byName.putIfAbsent(name, () => []).add(c);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      children: [
        PageTitle(
          title:
              '${byName.length} '
              '${byName.length == 1 ? 'subject' : 'subjects'}',
          subtitle:
              '${parse.classes.length} classes a week · check it before '
              'saving',
        ),
        const SizedBox(height: 18),

        for (final entry in byName.entries)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(17),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.key,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                for (final c in entry.value)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      '${_days[c.weekday]}  ${_time(c.startMinute)} – '
                      '${_time(c.endMinute)}'
                      '${c.room == null ? '' : '   ·   ${c.room}'}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ),

        if (parse.skipped > 0) ...[
          const SizedBox(height: 6),
          Text(
            '${parse.skipped} ${parse.skipped == 1 ? 'line' : 'lines'} could '
            'not be read and were left out. Add those by hand if they matter.',
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: AppColors.inkCoral,
            ),
          ),
        ],

        if (_error != null) ...[
          const SizedBox(height: 16),
          Text(
            _error!,
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],

        const SizedBox(height: 24),
        PrimaryPillButton(
          label: _saving ? 'Saving…' : 'Save to the class',
          icon: Icons.check_rounded,
          onPressed: _saving ? null : _save,
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: _saving ? null : () => setState(() => _parse = null),
          child: const Text('Start over'),
        ),
      ],
    );
  }
}

/// One numbered step, with the single thing it asks for.
class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.title,
    required this.body,
    required this.done,
    required this.action,
    required this.onTap,
    this.last = false,
  });

  final int number;
  final String title;
  final String body;
  final bool done;
  final String action;
  final VoidCallback? onTap;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: done
                    ? AppColors.inkMint
                    : enabled
                    ? AppColors.primary
                    : AppColors.border,
                shape: BoxShape.circle,
              ),
              child: done
                  ? const Icon(
                      Icons.check_rounded,
                      size: 16,
                      color: Colors.white,
                    )
                  : Text(
                      '$number',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: enabled ? Colors.white : AppColors.textMuted,
                      ),
                    ),
            ),
            if (!last)
              Container(
                width: 2,
                height: 54,
                margin: const EdgeInsets.symmetric(vertical: 4),
                color: AppColors.border,
              ),
          ],
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: last ? 0 : 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 3),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: enabled
                        ? AppColors.textPrimary
                        : AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 9),
                OutlinedButton(
                  onPressed: onTap == null
                      ? null
                      : () {
                          Feel.select();
                          onTap!();
                        },
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    side: BorderSide(
                      color: enabled ? AppColors.primary : AppColors.border,
                    ),
                    foregroundColor: AppColors.primary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    action,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
