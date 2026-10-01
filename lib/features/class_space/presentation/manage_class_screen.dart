import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../data/class_admin_repo.dart';
import '../data/class_server.dart';
import 'announce_screen.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import 'class_field.dart';
import 'import_week_screen.dart';
import 'subject_people_screen.dart';
import 'subject_timetable_screen.dart';

/// Everything a CR does, on one screen.
///
/// One screen rather than five, because a CR is a student with a timetable of
/// their own — they do this between lectures, on a phone, standing up. The
/// screen is ordered by what needs doing: anybody waiting to be let in first,
/// then the subjects, each one showing its own gaps.
class ManageClassScreen extends StatefulWidget {
  const ManageClassScreen({super.key});

  @override
  State<ManageClassScreen> createState() => _ManageClassScreenState();
}

class _ManageClassScreenState extends State<ManageClassScreen> {
  static const _repo = ClassAdminRepo();

  ({String id, String name, String joinCode, List<ManagedSubject> subjects})?
  _class;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await ClassServer.init();
    final loaded = await _repo.load();
    if (!mounted) return;
    setState(() {
      _class = loaded;
      _loading = false;
    });
  }

  /// Build the whole week from a photo of the timetable.
  Future<void> _importWeek(String classId, String className) async {
    Feel.select();
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            ImportWeekScreen(classId: classId, className: className),
        settings: const RouteSettings(name: '/class/import'),
      ),
    );
    if (done == true) await _load();
  }

  Future<void> _addSubject() async {
    final cls = _class;
    if (cls == null) return;
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SubjectSheet(classId: cls.id),
    );
    if (added == true) await _load();
  }

  Future<void> _editSubject(ManagedSubject subject) async {
    final cls = _class;
    if (cls == null) return;
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SubjectSheet(classId: cls.id, existing: subject),
    );
    if (changed == true) await _load();
  }

  Future<void> _removeSubject(ManagedSubject subject) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Remove ${subject.name}?'),
        content: Text(
          subject.enrolled == 0
              ? 'Nobody is enrolled in it yet, so this affects no one.'
              : 'It comes off ${subject.enrolled} '
                    '${subject.enrolled == 1 ? 'student\'s' : 'students\''} '
                    'timetable, and the lectures shared for it go with it.',
          style: TextStyle(color: AppColors.textSecondary, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await _repo.removeSubject(subject.id);
      await _load();
    } on ClassError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cls = _class;
    final waiting = cls == null
        ? 0
        : cls.subjects.fold<int>(0, (sum, s) => sum + s.waiting);

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: cls == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () {
                Feel.select();
                _addSubject();
              },
              backgroundColor: AppColors.primary,
              icon: const Icon(Icons.add_rounded, color: Colors.white),
              label: const Text(
                'Subject',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : cls == null
            ? _NoClass(onRetry: _load)
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 90),
                  children: [
                    PageTitle(
                      title: cls.name,
                      subtitle: waiting > 0
                          ? '$waiting ${waiting == 1 ? 'person' : 'people'} '
                                'waiting to be let in'
                          : '${cls.subjects.length} '
                                '${cls.subjects.length == 1 ? 'subject' : 'subjects'}',
                      showBack: true,
                    ),
                    const SizedBox(height: 16),

                    _CodeCard(code: cls.joinCode, className: cls.name),
                    const SizedBox(height: 24),

                    if (cls.subjects.isEmpty)
                      _NoSubjects(onImport: () => _importWeek(cls.id, cls.name))
                    else ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const _Heading('Subjects'),
                          GestureDetector(
                            onTap: () => _importWeek(cls.id, cls.name),
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Text(
                                'IMPORT A TIMETABLE',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.8,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      for (final s in cls.subjects)
                        _SubjectCard(
                          subject: s,
                          onPeople: () async {
                            Feel.select();
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => SubjectPeopleScreen(
                                  subjectId: s.id,
                                  subjectName: s.name,
                                ),
                                settings: const RouteSettings(
                                  name: '/class/people',
                                ),
                              ),
                            );
                            await _load();
                          },
                          onTimetable: () async {
                            Feel.select();
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => SubjectTimetableScreen(
                                  subjectId: s.id,
                                  subjectName: s.name,
                                  slots: s.slots,
                                ),
                                settings: const RouteSettings(
                                  name: '/class/timetable',
                                ),
                              ),
                            );
                            await _load();
                          },
                          onAnnounce: () async {
                            Feel.select();
                            final posted = await Navigator.of(context)
                                .push<bool>(
                                  MaterialPageRoute(
                                    builder: (_) => AnnounceScreen(
                                      subjectId: s.id,
                                      subjectName: s.name,
                                      studentCount: s.enrolled,
                                    ),
                                    settings: const RouteSettings(
                                      name: '/class/announce',
                                    ),
                                  ),
                                );
                            if (posted == true && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Posted to everyone taking ${s.name}',
                                  ),
                                ),
                              );
                            }
                          },
                          onEdit: () => _editSubject(s),
                          onRemove: () => _removeSubject(s),
                        ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 10),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w900,
        letterSpacing: 1,
        color: AppColors.textMuted,
      ),
    ),
  );
}

/// The join code, because handing it out is the thing a CR does most often.
class _CodeCard extends StatelessWidget {
  const _CodeCard({required this.code, required this.className});

  final String code;
  final String className;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
    decoration: BoxDecoration(
      color: AppColors.primary.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.primary.withValues(alpha: 0.22)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'CLASS CODE',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1,
                  color: AppColors.primary.withValues(alpha: 0.75),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                code,
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 5,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Copy',
          onPressed: () {
            Clipboard.setData(ClipboardData(text: code));
            Feel.done();
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Code copied')));
          },
          icon: Icon(Icons.copy_rounded, size: 20, color: AppColors.primary),
        ),
        IconButton(
          tooltip: 'Send to your class',
          onPressed: () {
            Clipboard.setData(
              ClipboardData(
                text:
                    'Join $className on Lecto with the code $code — '
                    'your timetable, deadlines and lecture notes in one app.',
              ),
            );
            Feel.done();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Message copied — paste it in your class group'),
              ),
            );
          },
          icon: Icon(
            Icons.ios_share_rounded,
            size: 19,
            color: AppColors.primary,
          ),
        ),
      ],
    ),
  );
}

/// One subject, with whatever is missing from it said out loud.
class _SubjectCard extends StatelessWidget {
  const _SubjectCard({
    required this.subject,
    required this.onPeople,
    required this.onTimetable,
    required this.onAnnounce,
    required this.onEdit,
    required this.onRemove,
  });

  final ManagedSubject subject;
  final VoidCallback onPeople;
  final VoidCallback onTimetable;
  final VoidCallback onAnnounce;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  static const _days = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  static String _time(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    final suffix = h < 12 ? 'am' : 'pm';
    final hour = h % 12 == 0 ? 12 : h % 12;
    return m == 0
        ? '$hour$suffix'
        : '$hour:${m.toString().padLeft(2, '0')}$suffix';
  }

  @override
  Widget build(BuildContext context) {
    final tint = Color(
      int.tryParse(subject.color.replaceFirst('#', '0xFF')) ?? 0xFF6366F1,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 11),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(
          color: subject.waiting > 0 ? AppColors.primary : AppColors.border,
          width: subject.waiting > 0 ? 1.5 : 1,
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 6, 10),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 34,
                  decoration: BoxDecoration(
                    color: tint,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        subject.name,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (subject.teacher != null) subject.teacher!,
                          '${subject.enrolled} '
                              '${subject.enrolled == 1 ? 'student' : 'students'}',
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  icon: Icon(
                    Icons.more_vert_rounded,
                    color: AppColors.textMuted,
                  ),
                  onSelected: (value) {
                    Feel.select();
                    switch (value) {
                      case 'edit':
                        onEdit();
                      case 'remove':
                        onRemove();
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'edit',
                      child: Text('Rename, teacher'),
                    ),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text('Remove subject'),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // What is missing, said plainly. A CR cannot fix a gap they cannot
          // see, and both of these are invisible by nature: no timetable means
          // forty people get no reminders, and no recorder means the class
          // quietly goes without notes.
          if (subject.hasNoTimetable || subject.hasNobodyRecording)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                children: [
                  if (subject.hasNoTimetable)
                    _Gap(
                      icon: Icons.event_busy_rounded,
                      text: 'No timetable — nobody gets class reminders',
                      action: 'Add',
                      onTap: onTimetable,
                    ),
                  if (subject.hasNobodyRecording)
                    _Gap(
                      icon: Icons.mic_off_rounded,
                      text: 'Nobody is recording this one',
                      action: 'Choose',
                      onTap: onPeople,
                    ),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(33, 0, 16, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${subject.slots.map((s) => '${_days[s.weekday]} ${_time(s.startMinute)}').join('  ')}'
                  '   ·   ${subject.recorders.join(', ')} '
                  '${subject.recorders.length == 1 ? 'records' : 'record'}',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),

          Divider(height: 1, color: AppColors.border),
          Row(
            children: [
              Expanded(
                child: _Action(
                  icon: Icons.people_alt_rounded,
                  label: subject.waiting > 0
                      ? '${subject.waiting} waiting'
                      : 'Who is in',
                  highlight: subject.waiting > 0,
                  onTap: onPeople,
                ),
              ),
              Container(width: 1, height: 38, color: AppColors.border),
              Expanded(
                child: _Action(
                  icon: Icons.schedule_rounded,
                  label: subject.hasNoTimetable ? 'Set times' : 'Times',
                  onTap: onTimetable,
                ),
              ),
              Container(width: 1, height: 38, color: AppColors.border),
              Expanded(
                child: _Action(
                  icon: Icons.campaign_rounded,
                  label: 'Tell them',
                  onTap: onAnnounce,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A missing thing, with the one tap that fixes it.
class _Gap extends StatelessWidget {
  const _Gap({
    required this.icon,
    required this.text,
    required this.action,
    required this.onTap,
  });

  final IconData icon;
  final String text;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      children: [
        Icon(icon, size: 15, color: AppColors.inkCoral),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: AppColors.inkCoral,
            ),
          ),
        ),
        TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 30),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            foregroundColor: AppColors.inkCoral,
          ),
          child: Text(
            action,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
          ),
        ),
      ],
    ),
  );
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 16,
            color: highlight ? AppColors.primary : AppColors.textSecondary,
          ),
          const SizedBox(width: 7),
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: highlight ? AppColors.primary : AppColors.textSecondary,
            ),
          ),
        ],
      ),
    ),
  );
}

/// No subjects yet — the first thing a new class needs.
class _NoSubjects extends StatelessWidget {
  const _NoSubjects({required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 26, 20, 26),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(19),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      children: [
        Icon(Icons.library_books_rounded, size: 34, color: AppColors.textMuted),
        const SizedBox(height: 14),
        const Text(
          'Add your subjects',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 7),
        Text(
          'Every course your section takes, with when and where each one '
          'meets. That becomes the timetable for everyone who joins — they '
          'never type one.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.55,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 18),
        // Offered first, and deliberately: a CR has the timetable as a photo,
        // and typing six courses and thirteen classes into a form is the kind
        // of job that gets started and not finished.
        PrimaryPillButton(
          label: 'Import from a photo',
          icon: Icons.photo_library_rounded,
          onPressed: onImport,
        ),
        const SizedBox(height: 10),
        Text(
          'Same as importing your own timetable — your AI reads the picture.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
        ),
      ],
    ),
  );
}

/// Opened by somebody who is not a CR of anything, or with no signal.
///
/// It used to say "pull down to try again" while sitting outside the
/// RefreshIndicator, so pulling did nothing at all. An instruction that does
/// not work is worse than none: it makes the person think the app is broken
/// in a second way.
class _NoClass extends StatelessWidget {
  const _NoClass({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.cloud_off_rounded, size: 40, color: AppColors.textMuted),
          const SizedBox(height: 18),
          const Text(
            'Could not load your class',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            'Check your signal and try again.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 22),
          OutlinedButton(
            onPressed: () {
              Feel.select();
              onRetry();
            },
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
              side: const BorderSide(color: AppColors.border),
              foregroundColor: AppColors.textPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: const Text(
              'Try again',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 14),
          TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('Go back'),
          ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Adding and editing a subject
// ---------------------------------------------------------------------------

class _SubjectSheet extends StatefulWidget {
  const _SubjectSheet({required this.classId, this.existing});

  final String classId;
  final ManagedSubject? existing;

  @override
  State<_SubjectSheet> createState() => _SubjectSheetState();
}

class _SubjectSheetState extends State<_SubjectSheet> {
  static const _repo = ClassAdminRepo();

  /// The same palette the app uses for its own subject folders, so a class
  /// subject does not look like a different kind of thing once it arrives.
  static const _palette = [
    '#5244e3',
    '#2e78e6',
    '#128b62',
    '#dc2626',
    '#7c3aed',
    '#0e7490',
    '#b45309',
    '#be185d',
  ];

  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _teacher = TextEditingController(
    text: widget.existing?.teacher ?? '',
  );
  late String _color = widget.existing?.color ?? _palette.first;
  late bool _isLab = widget.existing?.isLab ?? false;

  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _teacher.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _name.text.trim().isEmpty) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.existing == null) {
        await _repo.addSubject(
          classId: widget.classId,
          name: _name.text,
          teacher: _teacher.text,
          color: _color,
          isLab: _isLab,
        );
      } else {
        await _repo.editSubject(
          subjectId: widget.existing!.id,
          name: _name.text,
          teacher: _teacher.text,
          color: _color,
        );
      }
      Feel.done();
      if (mounted) Navigator.pop(context, true);
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
    child: Container(
      decoration: const BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              widget.existing == null ? 'New subject' : 'Edit subject',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 20),
            ClassField(
              controller: _name,
              label: 'Course name',
              hint: 'e.g. Advanced Database Systems',
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            ClassField(
              controller: _teacher,
              label: 'Teacher',
              hint: 'Who takes it',
              optional: true,
            ),
            const SizedBox(height: 20),

            Text(
              'COLOUR',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              children: [
                for (final c in _palette)
                  GestureDetector(
                    onTap: () {
                      Feel.tap();
                      setState(() => _color = c);
                    },
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Color(int.parse(c.replaceFirst('#', '0xFF'))),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _color == c
                              ? AppColors.textPrimary
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),

            if (widget.existing == null) ...[
              const SizedBox(height: 18),
              GestureDetector(
                onTap: () {
                  Feel.tap();
                  setState(() => _isLab = !_isLab);
                },
                child: Row(
                  children: [
                    Icon(
                      _isLab
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded,
                      size: 21,
                      color: _isLab ? AppColors.primary : AppColors.textMuted,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'This is a lab',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 31),
                child: Text(
                  'A lab has its own marks, so it gets its own folder.',
                  style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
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
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _name.text.trim().isEmpty || _saving ? null : _save,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
                child: Text(
                  _saving
                      ? 'Saving…'
                      : widget.existing == null
                      ? 'Add subject'
                      : 'Save',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
