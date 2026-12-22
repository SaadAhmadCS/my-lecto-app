import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../../core/di/service_locator.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/class_models.dart';
import '../data/class_server.dart';
import '../services/class_sync.dart';
import 'class_field.dart';
import 'class_message.dart';

/// The kinds of thing a CR says: how each is stored, what it is called, its
/// picture, and whether it has a date. Assignment first because it is most of
/// what gets posted.
const _kinds = [
  ('assignment', 'Assignment', Icons.assignment_rounded, true),
  ('quiz', 'Quiz', Icons.quiz_rounded, true),
  ('slides', 'Slides or notes', Icons.slideshow_rounded, false),
  ('cancelled', 'Class cancelled', Icons.event_busy_rounded, false),
  ('notice', 'Something else', Icons.campaign_rounded, false),
];

(String, String, IconData, bool) _kind(String wire) =>
    _kinds.firstWhere((k) => k.$1 == wire, orElse: () => _kinds.last);

String _dateLabel(DateTime when) {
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
  return '${weekdayNames[when.weekday]} ${when.day} ${months[when.month]}';
}

/// What a CR tells the class.
///
/// There is no feed for these to land in. An assignment goes straight into
/// everybody's Tasks and a quiz into their Quizzes, dated, with the CR's name
/// on it — which is the whole difference from a message in a group chat that
/// scrolls away by evening.
///
/// What was posted already is listed underneath, because a deadline moves and
/// a wrong date on fifty phones is worse than no date at all.
class AnnounceScreen extends StatefulWidget {
  const AnnounceScreen({
    super.key,
    required this.subjectId,
    required this.subjectName,
    required this.studentCount,
    this.editing,
  });

  final String subjectId;
  final String subjectName;
  final int studentCount;

  /// The one to correct, or null to write a new one.
  final Announcement? editing;

  @override
  State<AnnounceScreen> createState() => _AnnounceScreenState();
}

class _AnnounceScreenState extends State<AnnounceScreen> {
  late final _title = TextEditingController(text: widget.editing?.title ?? '');
  late final _body = TextEditingController(text: widget.editing?.body ?? '');
  late String _what = widget.editing?.kind ?? 'assignment';
  late DateTime? _due = widget.editing?.dueAt;

  /// One draft, however many times it has to be sent.
  String _draft = const Uuid().v4();

  bool _urgent = false;
  bool _sending = false;
  bool _done = false;
  String? _error;

  List<Announcement>? _posted;
  String? _postedError;

  bool get _editing => widget.editing != null;
  bool get _wantsDate => _kind(_what).$4;

  /// Whether going back would throw away something they typed.
  bool get _unsaved {
    if (_done) return false;
    final old = widget.editing;
    return _title.text.trim() != (old?.title ?? '') ||
        _body.text.trim() != (old?.body ?? '') ||
        (old != null && (_due != old.dueAt || _what != old.kind));
  }

  @override
  void initState() {
    super.initState();
    if (!_editing) _loadPosted();
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _loadPosted() async {
    try {
      final posted = await ClassServer.announcements(widget.subjectId);
      if (!mounted) return;
      setState(() {
        _posted = posted;
        _postedError = null;
      });
    } on ClassError catch (e) {
      if (mounted) setState(() => _postedError = e.message);
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = now.subtract(const Duration(days: 1));
    final last = now.add(const Duration(days: 365));
    // The date being corrected may be last month's, and a calendar asked to
    // open outside the days it is allowed to show does not open at all.
    var start = _due ?? now.add(const Duration(days: 7));
    if (start.isBefore(first)) start = now;
    if (start.isAfter(last)) start = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: start,
      firstDate: first,
      lastDate: last,
      helpText: _what == 'quiz' ? 'When is the quiz' : 'When is it due',
    );
    if (picked != null && mounted) setState(() => _due = picked);
  }

  Future<void> _send() async {
    if (_sending || _title.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _error = null;
    });
    final due = _wantsDate ? _due : null;
    try {
      if (widget.editing case final old?) {
        await ClassServer.editAnnouncement(
          id: old.id,
          kind: _what,
          title: _title.text,
          body: _body.text,
          dueAt: due,
        );
      } else {
        await ClassServer.announce(
          id: _draft,
          subjectId: widget.subjectId,
          kind: _what,
          title: _title.text,
          body: _body.text,
          dueAt: due,
          urgent: _urgent,
        );
      }
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message;
      });
      return;
    }

    Feel.done();
    // The CR takes the subject too, usually, and looks at their own Tasks to
    // see whether it worked.
    unawaited(sl<ClassSync>().run());
    if (!mounted) return;
    if (_editing) {
      setState(() => _done = true);
      Navigator.of(context).pop(true);
      return;
    }
    _say('Posted to everyone taking ${widget.subjectName}');
    setState(() {
      _sending = false;
      _title.clear();
      _body.clear();
      _due = null;
      _urgent = false;
      _draft = const Uuid().v4();
    });
    await _loadPosted();
  }

  Future<void> _edit(Announcement post) async {
    Feel.select();
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AnnounceScreen(
          subjectId: widget.subjectId,
          subjectName: widget.subjectName,
          studentCount: widget.studentCount,
          editing: post,
        ),
        settings: const RouteSettings(name: '/class/announce/edit'),
      ),
    );
    if (saved != true) return;
    _say('Changed for everybody');
    await _loadPosted();
  }

  Future<void> _delete(Announcement post) async {
    final sure = await askFirst(
      context,
      title: 'Delete "${post.title}"?',
      body:
          'It disappears from everybody\'s phone the next time they open '
          'Lecto. It cannot be brought back.',
      yes: 'Delete',
      danger: true,
    );
    if (!sure) return;
    try {
      await ClassServer.deleteAnnouncement(post.id);
      _say('Deleted');
      unawaited(sl<ClassSync>().run());
    } on ClassError catch (e) {
      _say(e.message);
    }
    await _loadPosted();
  }

  Future<void> _leave() async {
    final sure = await askFirst(
      context,
      title: _editing ? 'Leave without saving?' : 'Leave without posting?',
      body: 'What you typed will be lost.',
      yes: 'Leave',
      danger: true,
    );
    if (!sure || !mounted) return;
    setState(() => _done = true);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_unsaved,
    onPopInvokedWithResult: (left, _) {
      if (!left && !_sending) _leave();
    },
    child: Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(widget.subjectName)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          PageTitle(
            title: _editing ? 'Change it' : 'Tell the class',
            subtitle: _editing
                ? 'Everybody gets the new version'
                : widget.studentCount == 0
                ? 'Nobody is in this subject yet. Whoever joins will see it'
                : 'Goes to ${widget.studentCount} '
                      '${widget.studentCount == 1 ? 'student' : 'students'}',
          ),
          const SizedBox(height: 20),

          for (final (value, label, icon, _) in _kinds)
            _KindRow(
              label: label,
              icon: icon,
              picked: _what == value,
              onTap: () {
                Feel.tap();
                setState(() => _what = value);
              },
            ),
          const SizedBox(height: 22),

          ClassField(
            controller: _title,
            label: _what == 'cancelled' ? 'Which class, and why' : 'What is it',
            hint: switch (_what) {
              'assignment' => 'e.g. Assignment 3',
              'quiz' => 'e.g. Quiz 2, chapters 4 and 5',
              'cancelled' => 'e.g. Tomorrow 8:30, teacher away',
              _ => 'In a few words',
            },
            formatters: [LengthLimitingTextInputFormatter(140)],
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          ClassField(
            controller: _body,
            label: 'Details',
            hint: 'What to submit, how it is marked, anything the teacher said',
            lines: 4,
            optional: true,
            help: 'Shown with it, so nobody has to ask in the group.',
            onChanged: (_) => setState(() {}),
          ),

          if (_wantsDate) ...[
            const SizedBox(height: 20),
            _DateRow(
              due: _due,
              ask: _what == 'quiz' ? 'When is it?' : 'When is it due?',
              onPick: _pickDate,
              onClear: () => setState(() => _due = null),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                _due == null
                    ? 'Without a date it sits in their tasks with no deadline.'
                    : 'It appears in their calendar and counts down.',
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          ],

          if (!_editing) ...[
            const SizedBox(height: 22),
            _BuzzRow(
              on: _urgent,
              onTap: () {
                Feel.tap();
                setState(() => _urgent = !_urgent);
              },
            ),
          ],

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
            label: _editing
                ? (_sending ? 'Saving…' : 'Save the change')
                : (_sending ? 'Posting…' : 'Post to the class'),
            icon: _editing ? Icons.check_rounded : Icons.send_rounded,
            onPressed: _title.text.trim().isEmpty || _sending ? null : _send,
          ),
          const SizedBox(height: 12),
          Text(
            _editing
                ? 'Whoever ticked it off already keeps their tick.'
                : 'Your name is on it. You can change or delete it afterwards.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
          ),

          if (!_editing) ..._alreadyPosted(),
        ],
      ),
    ),
  );

  List<Widget> _alreadyPosted() {
    final posted = _posted;
    return [
      const SizedBox(height: 34),
      const Text(
        'Posted already',
        style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 12),
      if (posted == null && _postedError == null)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (posted == null)
        Row(
          children: [
            Expanded(
              child: Text(
                _postedError!,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            TextButton(onPressed: _loadPosted, child: const Text('Try again')),
          ],
        )
      else if (posted.isEmpty)
        const Text(
          'Nothing yet.',
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        )
      else
        for (final post in posted)
          _PostedRow(
            post: post,
            onEdit: () => _edit(post),
            onDelete: () => _delete(post),
          ),
    ];
  }
}

/// One announcement that is already on people's phones.
class _PostedRow extends StatelessWidget {
  const _PostedRow({
    required this.post,
    required this.onEdit,
    required this.onDelete,
  });

  final Announcement post;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        onTap: onEdit,
        borderRadius: BorderRadius.circular(15),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 2, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Icon(
                _kind(post.kind).$3,
                size: 19,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      post.title,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (post.dueAt case final due?)
                          '${post.kind == 'quiz' ? 'On' : 'Due'} '
                              '${_dateLabel(due)}',
                        '${post.author}, ${agoFrom(post.createdAt)}',
                        if (post.edited) 'changed since',
                      ].join(' · '),
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<VoidCallback>(
                icon: const Icon(
                  Icons.more_vert_rounded,
                  color: AppColors.textMuted,
                ),
                tooltip: 'Change or delete',
                onSelected: (act) => act(),
                itemBuilder: (context) => [
                  PopupMenuItem(value: onEdit, child: const Text('Change it')),
                  PopupMenuItem(value: onDelete, child: const Text('Delete')),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _DateRow extends StatelessWidget {
  const _DateRow({
    required this.due,
    required this.ask,
    required this.onPick,
    required this.onClear,
  });

  final DateTime? due;
  final String ask;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onPick,
    borderRadius: BorderRadius.circular(15),
    child: Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      constraints: const BoxConstraints(minHeight: 54),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: due == null ? AppColors.border : AppColors.primary,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.event_rounded,
            size: 19,
            color: due == null ? AppColors.textMuted : AppColors.primary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              due == null ? ask : _dateLabel(due!),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: due == null
                    ? AppColors.textMuted
                    : AppColors.textPrimary,
              ),
            ),
          ),
          if (due != null)
            IconButton(
              onPressed: onClear,
              tooltip: 'No date',
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: AppColors.textMuted,
              ),
            ),
        ],
      ),
    ),
  );
}

/// Whether this one makes fifty phones ring.
///
/// Push is deliberately opt-in per post. If everything buzzed, the class
/// would mute Lecto inside a week — and then the one message that mattered is
/// the one nobody sees, which is the group-chat problem this is here to fix.
class _BuzzRow extends StatelessWidget {
  const _BuzzRow({required this.on, required this.onTap});

  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(15),
    child: Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 16, 13),
      decoration: BoxDecoration(
        color: on
            ? AppColors.primary.withValues(alpha: 0.07)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: on ? AppColors.primary : AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            on
                ? Icons.notifications_active_rounded
                : Icons.notifications_none_rounded,
            size: 20,
            color: on ? AppColors.primary : AppColors.textMuted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  on ? 'Their phones will buzz' : 'Buzz their phones',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: on ? AppColors.primary : AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  'For something that cannot wait until they next open the '
                  'app. Use it rarely and it will keep working.',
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
                const Icon(
                  Icons.check_rounded,
                  size: 18,
                  color: AppColors.primary,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
