import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/class_server.dart';
import 'class_field.dart';

/// What a CR tells the class.
///
/// There is no feed for these to land in. An assignment goes straight into
/// everybody's Tasks and a quiz into their Quizzes, dated, with the CR's name
/// on it — which is the whole difference from a message in a group chat that
/// scrolls away by evening.
class AnnounceScreen extends StatefulWidget {
  const AnnounceScreen({
    super.key,
    required this.subjectId,
    required this.subjectName,
    required this.studentCount,
  });

  final String subjectId;
  final String subjectName;
  final int studentCount;

  @override
  State<AnnounceScreen> createState() => _AnnounceScreenState();
}

class _AnnounceScreenState extends State<AnnounceScreen> {
  final _title = TextEditingController();
  final _body = TextEditingController();

  String _kind = 'assignment';
  DateTime? _due;
  bool _urgent = false;
  bool _sending = false;
  String? _error;

  /// The kinds, in the order a CR needs them. Assignment first because it is
  /// most of what gets posted.
  static const _kinds = [
    ('assignment', 'Assignment', Icons.assignment_rounded, true),
    ('quiz', 'Quiz', Icons.quiz_rounded, true),
    ('slides', 'Slides or notes', Icons.slideshow_rounded, false),
    ('cancelled', 'Class cancelled', Icons.event_busy_rounded, false),
    ('notice', 'Something else', Icons.campaign_rounded, false),
  ];

  bool get _wantsDate => _kinds.firstWhere((k) => k.$1 == _kind).$4;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _due ?? now.add(const Duration(days: 7)),
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365)),
      helpText: _kind == 'quiz' ? 'When is the quiz' : 'When is it due',
    );
    if (picked != null) setState(() => _due = picked);
  }

  Future<void> _send() async {
    if (_sending || _title.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ClassServer.announce(
        subjectId: widget.subjectId,
        kind: _kind,
        title: _title.text,
        body: _body.text,
        dueAt: _wantsDate ? _due : null,
        urgent: _urgent,
      );
      Feel.done();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message;
      });
    }
  }

  static String _dateLabel(DateTime when) {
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
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    appBar: AppBar(title: Text(widget.subjectName)),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      children: [
        PageTitle(
          title: 'Tell the class',
          subtitle: widget.studentCount == 0
              ? 'Nobody is enrolled in this subject yet'
              : 'Goes to ${widget.studentCount} '
                    '${widget.studentCount == 1 ? 'student' : 'students'}',
        ),
        const SizedBox(height: 20),

        for (final (value, label, icon, _) in _kinds)
          _KindRow(
            label: label,
            icon: icon,
            picked: _kind == value,
            onTap: () {
              Feel.tap();
              setState(() {
                _kind = value;
                if (!_wantsDate) _due = null;
              });
            },
          ),
        const SizedBox(height: 22),

        ClassField(
          controller: _title,
          label: _kind == 'cancelled' ? 'Which class, and why' : 'What is it',
          hint: switch (_kind) {
            'assignment' => 'e.g. Assignment 3',
            'quiz' => 'e.g. Quiz 2, chapters 4 and 5',
            'cancelled' => 'e.g. Tomorrow 8:30, teacher away',
            _ => 'In a few words',
          },
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        ClassField(
          controller: _body,
          label: 'Details',
          hint: 'What to submit, how it is marked, anything the teacher said',
          lines: 4,
          optional: true,
          help: 'Shown with the task, so nobody has to ask in the group.',
        ),

        if (_wantsDate) ...[
          const SizedBox(height: 20),
          InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(15),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 15, 12, 15),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(
                  color: _due == null ? AppColors.border : AppColors.primary,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.event_rounded,
                    size: 19,
                    color: _due == null
                        ? AppColors.textMuted
                        : AppColors.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _due == null
                          ? (_kind == 'quiz'
                                ? 'When is it?'
                                : 'When is it due?')
                          : _dateLabel(_due!),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: _due == null
                            ? AppColors.textMuted
                            : AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (_due != null)
                    IconButton(
                      onPressed: () => setState(() => _due = null),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              _due == null
                  ? 'Without a date it sits in their tasks with no deadline.'
                  : 'It appears in their calendar and counts down.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: AppColors.textMuted,
              ),
            ),
          ),
        ],

        const SizedBox(height: 22),

        // Push is deliberately opt-in per post. If everything buzzed, the
        // class would mute Lecto inside a week — and then the one message
        // that mattered is the one nobody sees, which is the group-chat
        // problem this is here to fix.
        InkWell(
          onTap: () {
            Feel.tap();
            setState(() => _urgent = !_urgent);
          },
          borderRadius: BorderRadius.circular(15),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 13, 16, 13),
            decoration: BoxDecoration(
              color: _urgent
                  ? AppColors.primary.withValues(alpha: 0.07)
                  : AppColors.surface,
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: _urgent ? AppColors.primary : AppColors.border,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _urgent
                      ? Icons.notifications_active_rounded
                      : Icons.notifications_none_rounded,
                  size: 20,
                  color: _urgent ? AppColors.primary : AppColors.textMuted,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Buzz their phones',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: _urgent
                              ? AppColors.primary
                              : AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'For something that cannot wait until they next open '
                        'the app. Use it rarely and it will keep working.',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.45,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        if (_error != null) ...[
          const SizedBox(height: 18),
          Text(
            _error!,
            style: const TextStyle(
              fontSize: 13,
              height: 1.5,
              color: AppColors.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],

        const SizedBox(height: 26),
        PrimaryPillButton(
          label: _sending ? 'Posting…' : 'Post to the class',
          icon: Icons.send_rounded,
          onPressed: _title.text.trim().isEmpty || _sending ? null : _send,
        ),
        const SizedBox(height: 12),
        Text(
          'Your name is on it. You can edit or delete it afterwards.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
        ),
      ],
    ),
  );
}

/// One kind to pick, as a row rather than a chip: five chips wrap into an
/// unreadable block, and these have names of very different lengths.
class _KindRow extends StatelessWidget {
  const _KindRow({
    required this.label,
    required this.icon,
    required this.picked,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: picked
          ? AppColors.primary.withValues(alpha: 0.08)
          : AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: picked ? AppColors.primary : AppColors.border,
              width: picked ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 19,
                color: picked ? AppColors.primary : AppColors.textSecondary,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: picked ? FontWeight.w800 : FontWeight.w600,
                    color: picked ? AppColors.primary : AppColors.textPrimary,
                  ),
                ),
              ),
              if (picked)
                Icon(Icons.check_rounded, size: 18, color: AppColors.primary),
            ],
          ),
        ),
      ),
    ),
  );
}
