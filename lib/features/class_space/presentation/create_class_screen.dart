import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/class_server.dart';
import 'class_field.dart';

/// Naming the class, once the admin has verified the CR.
///
/// Deliberately one field. The CR has just filled in a seven-field form to be
/// verified, and the server already knows their university and department from
/// it — asking twice would be the app not listening.
class CreateClassScreen extends StatefulWidget {
  const CreateClassScreen({super.key, this.section});

  /// The section they claimed when asking to be verified, used as the
  /// suggestion so the usual case is one tap.
  final String? section;

  @override
  State<CreateClassScreen> createState() => _CreateClassScreenState();
}

class _CreateClassScreenState extends State<CreateClassScreen> {
  late final _name = TextEditingController(text: widget.section ?? '');

  bool _making = false;
  String? _error;
  ({String id, String name, String joinCode})? _made;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_making || _name.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _making = true;
      _error = null;
    });
    try {
      final made = await ClassServer.createClass(name: _name.text);
      Feel.done();
      if (!mounted) return;
      setState(() {
        _made = made;
        _making = false;
      });
    } on ClassError catch (e) {
      // The answer can be lost after the class was made. Trying again then
      // says "you have already created a class", which is a wall with no door
      // in it unless this goes and looks.
      final status = await ClassServer.crStatus();
      if (!mounted) return;
      if (status?.hasClass ?? false) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _making = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Going back from "BCS-6A exists" still means it exists.
    canPop: _made == null,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) Navigator.of(context).pop(true);
    },
    child: Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: _made == null ? _form() : _Made(made: _made!)),
    ),
  );

  Widget _form() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
    children: [
      const PageTitle(
        title: 'Name your class',
        subtitle: 'What your section is actually called',
        showBack: true,
      ),
      const SizedBox(height: 22),
      ClassField(
        controller: _name,
        label: 'Class name',
        hint: 'e.g. BCS-6A',
        capitals: TextCapitalization.characters,
        onChanged: (_) => setState(() {}),
        onSubmit: (_) => _create(),
      ),
      const SizedBox(height: 10),
      Text(
        'Your classmates will see this, so use the name they would recognise.',
        style: TextStyle(fontSize: 12, height: 1.5, color: AppColors.textMuted),
      ),
      if (_error != null) ...[
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.error.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.error.withValues(alpha: 0.25)),
          ),
          child: Text(
            _error!,
            style: const TextStyle(fontSize: 13, height: 1.5),
          ),
        ),
      ],
      const SizedBox(height: 28),
      PrimaryPillButton(
        label: _making ? 'Creating…' : 'Create',
        onPressed: _name.text.trim().isEmpty || _making ? null : _create,
      ),
    ],
  );
}

/// Made — and here is the code, which is the only thing they need next.
class _Made extends StatelessWidget {
  const _Made({required this.made});

  final ({String id, String name, String joinCode}) made;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(24, 60, 24, 40),
    children: [
      Icon(Icons.celebration_rounded, size: 46, color: AppColors.inkMint),
      const SizedBox(height: 20),
      Text(
        '${made.name} exists',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 10),
      Text(
        'This is the code your section needs. Anyone with it can ask to join '
        'the subjects they take — and you decide who gets in.',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13.5,
          height: 1.6,
          color: AppColors.textSecondary,
        ),
      ),
      const SizedBox(height: 26),

      // The code, big. It gets read aloud across a lecture theatre and typed
      // by forty people, so it is set wide and in one weight, with the
      // characters people confuse already left out of the alphabet.
      GestureDetector(
        onTap: () {
          Clipboard.setData(ClipboardData(text: made.joinCode));
          Feel.done();
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Code copied')));
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 24),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
          ),
          child: Column(
            children: [
              Text(
                made.joinCode,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 38,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 7,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'tap to copy',
                style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ),

      const SizedBox(height: 26),
      _Step(
        number: 1,
        title: 'Add your subjects',
        body:
            'Every course your section takes, with when and where it meets. '
            'That timetable becomes everybody\'s, and their reminders come '
            'from it.',
      ),
      _Step(
        number: 2,
        title: 'Share the code',
        body:
            'Paste it in your class group. Students tick the subjects they '
            'take and you approve them.',
      ),
      _Step(
        number: 3,
        title: 'Name who records',
        body:
            'Two or three per subject. They record the lecture, send it to '
            'their AI, paste it back — and the whole class gets it.',
        last: true,
      ),

      const SizedBox(height: 26),
      PrimaryPillButton(
        label: 'Add subjects now',
        icon: Icons.arrow_forward_rounded,
        onPressed: () {
          Feel.select();
          Navigator.of(context).pop(true);
        },
      ),
    ],
  );
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.title,
    required this.body,
    this.last = false,
  });

  final int number;
  final String title;
  final String body;
  final bool last;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Column(
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.primary,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$number',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w900,
                color: Colors.white,
              ),
            ),
          ),
          if (!last)
            Container(
              width: 2,
              height: 46,
              margin: const EdgeInsets.symmetric(vertical: 3),
              color: AppColors.border,
            ),
        ],
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Padding(
          padding: EdgeInsets.only(bottom: last ? 0 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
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
            ],
          ),
        ),
      ),
    ],
  );
}
