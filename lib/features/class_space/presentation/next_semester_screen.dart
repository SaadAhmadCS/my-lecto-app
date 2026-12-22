import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/class_admin_repo.dart';
import '../data/class_models.dart';
import '../data/class_server.dart';
import 'class_field.dart';

/// Moving the class on to its next semester.
///
/// The subjects running now end: their lectures and announcements stay, on
/// every phone and on the study site, filed away under the name the class had.
/// Their timetable stops. The class takes its new name, and the CR adds the
/// new subjects, which everybody already in the class is offered and let
/// straight into.
///
/// Pops with the new name once it is done.
class NextSemesterScreen extends StatefulWidget {
  const NextSemesterScreen({super.key, required this.cls});

  final ManagedClass cls;

  @override
  State<NextSemesterScreen> createState() => _NextSemesterScreenState();
}

class _NextSemesterScreenState extends State<NextSemesterScreen> {
  static const _repo = ClassAdminRepo();

  late final _name = TextEditingController(
    text: nextClassName(widget.cls.name),
  );
  late final _endedAs = TextEditingController(text: widget.cls.name);
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    _endedAs.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final name = _name.text.trim();
    final endedAs = _endedAs.text.trim();
    if (name.isEmpty) {
      setState(() => _problem = 'Type what the class is called now.');
      return;
    }
    if (endedAs.isEmpty) {
      setState(() => _problem = 'Type a name to file this semester under.');
      return;
    }
    final n = widget.cls.subjects.length;
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.darkSurface,
        title: Text('Start $name?'),
        content: Text(
          n == 0
              ? 'The class is renamed $name on everybody\'s phone.'
              : '$n subject${n == 1 ? '' : 's'} end${n == 1 ? 's' : ''} on '
                    'everybody\'s phone and ${n == 1 ? 'is' : 'are'} filed '
                    'under $endedAs, with every lecture. Their timetable '
                    'stops. You can bring back one you end by mistake.',
          style: const TextStyle(height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Not yet'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Start $name'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;

    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await _repo.startNextTerm(
        classId: widget.cls.id,
        name: name,
        endedAs: endedAs,
      );
      if (!mounted) return;
      Feel.done();
      Navigator.of(context).pop(name);
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.cls.subjects.length;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
          children: [
            PageTitle(
              title: 'Next semester',
              subtitle: widget.cls.name,
              showBack: true,
            ),
            const SizedBox(height: 18),
            _What(
              icon: Icons.inventory_2_outlined,
              text: n == 0
                  ? 'No subjects are running, so only the name changes.'
                  : n == 1
                  ? 'The 1 subject running now ends. '
                        'Every lecture and announcement in it stays, on '
                        'every phone and on the study site, filed under the '
                        'name below.'
                  : 'The $n subjects running now end. '
                        'Every lecture and announcement in them stays, on '
                        'every phone and on the study site, filed under the '
                        'name below.',
            ),
            const _What(
              icon: Icons.event_busy_rounded,
              text:
                  'Their timetable and class reminders stop on everybody\'s '
                  'phone.',
            ),
            const _What(
              icon: Icons.how_to_reg_rounded,
              text:
                  'Then add this semester\'s subjects. Everybody already in '
                  'the class is offered them on their phone, and gets in '
                  'without waiting for you.',
            ),
            const _What(
              icon: Icons.key_rounded,
              text: 'The class code stays the same.',
            ),
            const SizedBox(height: 22),
            ClassField(
              controller: _name,
              label: 'What the class is called now',
              hint: 'Like BCS-7A',
              capitals: TextCapitalization.characters,
            ),
            const SizedBox(height: 16),
            ClassField(
              controller: _endedAs,
              label: 'File this semester under',
              hint: 'Like BCS-6A, or 6th semester',
              help: 'What everybody sees above these subjects from now on.',
              capitals: TextCapitalization.words,
              onSubmit: (_) => _start(),
            ),
            if (_problem != null) ...[
              const SizedBox(height: 14),
              Text(
                _problem!,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 24),
            PrimaryPillButton(
              label: _busy ? 'Starting…' : 'Start the next semester',
              icon: Icons.arrow_forward_rounded,
              onPressed: _busy ? null : _start,
            ),
          ],
        ),
      ),
    );
  }
}

/// One thing that will happen, with an icon.
class _What extends StatelessWidget {
  const _What({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: AppColors.tintLavender,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: AppColors.inkLavender),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              text,
              style: const TextStyle(fontSize: 13.5, height: 1.45),
            ),
          ),
        ),
      ],
    ),
  );
}
