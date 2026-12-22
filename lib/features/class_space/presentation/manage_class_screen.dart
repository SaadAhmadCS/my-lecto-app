import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/di/service_locator.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/class_admin_repo.dart';
import '../data/class_models.dart';
import '../data/class_server.dart';
import '../data/enrolment_store.dart';
import '../services/class_sync.dart';
import 'announce_screen.dart';
import 'class_crs_screen.dart';
import 'class_field.dart';
import 'class_message.dart';
import 'import_week_screen.dart';
import 'join_class_screen.dart';
import 'next_semester_screen.dart';
import 'subject_people_screen.dart';
import 'subject_timetable_screen.dart';
import 'waiting_people_screen.dart';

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

  ManagedClass? _class;

  /// Which one, for somebody who runs more than one.
  String? _classId;
  bool _loading = true;

  /// Why there is nothing to show, when that is not "you run no class".
  String? _error;

  /// Whether this phone takes any of the subjects it runs.
  bool _inOwnClass = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await EnrolmentStore.read();
      final loaded = await _repo.load(classId: _classId);
      if (!mounted) return;
      setState(() {
        _class = loaded;
        _classId = loaded?.id;
        _loading = false;
        _error = null;
        // In this semester's subjects. Being in last semester's is not being
        // in the class as it is now.
        _inOwnClass = EnrolmentStore.cached.any(
          (s) => s.classId == loaded?.id && !s.isEnded,
        );
      });
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _class == null ? e.message : null;
      });
      // What is on the screen is still what they knew a minute ago.
      if (_class != null) _say(e.message);
    }
  }

  /// Something about the class changed, and the CR is usually in it too.
  Future<void> _changed() async {
    await _load();
    unawaited(sl<ClassSync>().run());
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<T?> _open<T>(String name, Widget screen) {
    Feel.select();
    return Navigator.of(context).push<T>(
      MaterialPageRoute(
        builder: (_) => screen,
        settings: RouteSettings(name: '/class/$name'),
      ),
    );
  }

  /// Build the whole week from a photo of the timetable.
  Future<void> _importWeek(ManagedClass cls) async {
    final done = await _open<bool>('import', ImportWeekScreen(cls: cls));
    if (done == true) await _changed();
  }

  /// End this semester and rename the class.
  Future<void> _startNextTerm(ManagedClass cls) async {
    final name = await _open<String>(
      'next-semester',
      NextSemesterScreen(cls: cls),
    );
    if (name == null) return;
    _showEnded = false;
    await _changed();
    _say('$name has started. Add this semester\'s subjects.');
  }

  /// Bring back a subject ended by mistake.
  Future<void> _reopen(ManagedSubject subject) async {
    try {
      final slots = await _repo.reopenSubject(subject.id);
      _say(
        slots == 0
            ? '${subject.name} is back'
            : '${subject.name} is back, with $slots '
                  '${slots == 1 ? 'class' : 'classes'} a week',
      );
    } on ClassError catch (e) {
      _say(e.message);
    }
    await _changed();
  }

  /// Whether the past semesters' subjects are shown.
  bool _showEnded = false;

  Future<void> _editSubject(ManagedClass cls, [ManagedSubject? subject]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SubjectSheet(classId: cls.id, existing: subject),
    );
    if (saved == true) await _changed();
  }

  Future<void> _removeSubject(ManagedSubject subject) async {
    final ({int lectures, int posts}) inside;
    try {
      inside = await _repo.contentsOf(subject.id);
    } on ClassError catch (e) {
      _say(e.message);
      return;
    }
    if (!mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (_) => _RemoveSubjectDialog(subject: subject, inside: inside),
    );
    if (sure != true) return;
    try {
      await _repo.removeSubject(subject.id);
      _say('${subject.name} is gone from the class');
    } on ClassError catch (e) {
      _say(e.message);
    }
    await _changed();
  }

  @override
  Widget build(BuildContext context) {
    final cls = _class;

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: cls == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () {
                Feel.select();
                _editSubject(cls);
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
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 110),
                  children: cls == null ? _nothing() : _everything(cls),
                ),
              ),
      ),
    );
  }

  List<Widget> _nothing() => [
    const PageTitle(title: 'Your class', subtitle: 'For CRs', showBack: true),
    if (_error != null)
      ClassMessage(
        icon: Icons.cloud_off_rounded,
        title: 'Could not load your class',
        body: _error!,
        action: 'Try again',
        onAction: _load,
      )
    else
      ClassMessage(
        icon: Icons.no_accounts_rounded,
        title: 'This phone does not run a class',
        body:
            'If you are a CR on a new phone, or you removed Lecto and '
            'installed it again, your class is safe. Join it with the class '
            'code, then ask the other CR to add you again under "Who runs the '
            'class".',
        action: 'Check again',
        onAction: _load,
      ),
  ];

  List<Widget> _everything(ManagedClass cls) => [
    PageTitle(
      title: cls.name,
      subtitle:
          '${cls.subjects.length} '
          '${cls.subjects.length == 1 ? 'subject' : 'subjects'} · '
          '${cls.members.length} '
          '${cls.members.length == 1 ? 'student' : 'students'}',
      showBack: true,
    ),
    const SizedBox(height: 16),

    if (cls.peopleWaiting > 0) ...[
      _WaitingCard(
        people: cls.peopleWaiting,
        onTap: () async {
          await _open<void>('waiting', WaitingPeopleScreen(cls: cls));
          await _changed();
        },
      ),
      const SizedBox(height: 12),
    ],

    _CodeCard(cls: cls),
    const SizedBox(height: 24),

    if (cls.subjects.isEmpty)
      _NoSubjects(
        onImport: () => _importWeek(cls),
        newSemester: cls.ended.isNotEmpty,
      )
    else ...[
      if (!_inOwnClass) ...[
        _TakesNone(
          onChoose: () async {
            final joined = await _open<bool>(
              'code',
              EnterCodeScreen(code: cls.joinCode),
            );
            if (joined == true) await _load();
          },
        ),
        const SizedBox(height: 20),
      ],
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const _Heading('Subjects'),
          TextButton(
            onPressed: () => _importWeek(cls),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.primary,
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
            child: const Text('Import a timetable'),
          ),
        ],
      ),
      for (final s in cls.subjects)
        _SubjectCard(
          subject: s,
          onPeople: () async {
            await _open<void>(
              'people',
              SubjectPeopleScreen(subjectId: s.id, subjectName: s.name),
            );
            await _changed();
          },
          onTimetable: () async {
            await _open<void>(
              'timetable',
              SubjectTimetableScreen(
                subject: s,
                others: [
                  for (final other in cls.subjects)
                    if (other.id != s.id) other,
                ],
              ),
            );
            await _changed();
          },
          onAnnounce: () => _open<void>(
            'announce',
            AnnounceScreen(
              subjectId: s.id,
              subjectName: s.name,
              studentCount: s.enrolled,
            ),
          ),
          onEdit: () => _editSubject(cls, s),
          onRemove: () => _removeSubject(s),
        ),
    ],

    if (cls.ended.isNotEmpty) ...[
      const SizedBox(height: 14),
      _Row(
        icon: _showEnded
            ? Icons.expand_less_rounded
            : Icons.inventory_2_outlined,
        title: 'Past semesters',
        subtitle:
            '${cls.ended.length} '
            '${cls.ended.length == 1 ? 'subject' : 'subjects'}, with their '
            'lectures. Bring one back if it ended by mistake.',
        onTap: () {
          Feel.select();
          setState(() => _showEnded = !_showEnded);
        },
      ),
      if (_showEnded)
        for (final s in cls.ended)
          _EndedSubject(
            subject: s,
            onBringBack: () => _reopen(s),
            onRemove: () => _removeSubject(s),
          ),
    ],

    const SizedBox(height: 14),
    _Row(
      icon: Icons.admin_panel_settings_rounded,
      title: 'Who runs the class',
      subtitle: 'Add a second CR, in case one phone is lost',
      onTap: () => _open<void>('crs', ClassCrsScreen(cls: cls)),
    ),
    _Row(
      icon: Icons.school_rounded,
      title: 'Start next semester',
      subtitle: cls.subjects.isEmpty
          ? 'Rename the class for the semester ahead'
          : 'File these subjects away and rename the class',
      onTap: () => _startNextTerm(cls),
    ),
    for (final other in cls.others)
      _Row(
        icon: Icons.swap_horiz_rounded,
        title: other.name,
        subtitle: 'The other class you run',
        onTap: () {
          Feel.select();
          setState(() {
            _classId = other.id;
            _loading = true;
          });
          _load();
        },
      ),
  ];
}

/// People at the door, first, because it is the one thing here that somebody
/// else is standing around waiting for.
class _WaitingCard extends StatelessWidget {
  const _WaitingCard({required this.people, required this.onTap});

  final int people;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.primary,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$people ${people == 1 ? 'person is' : 'people are'} '
                    'waiting',
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 3),
                  const Text(
                    'They see nothing of the class until you let them in',
                    style: TextStyle(fontSize: 12.5, color: Colors.white),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white),
          ],
        ),
      ),
    ),
  );
}

/// A CR who runs eleven subjects and is in none of them.
///
/// Making a class does not put anybody in it, and a CR whose own Home stays
/// empty after an evening of setting it up decides that the app is broken.
class _TakesNone extends StatelessWidget {
  const _TakesNone({required this.onChoose});

  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
    decoration: BoxDecoration(
      color: AppColors.tintSky,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Your own phone is not in the class yet',
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            color: AppColors.inkSky,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Choose the subjects you take, and the timetable, deadlines and '
          'notes come to you like everybody else.',
          style: TextStyle(fontSize: 12.5, height: 1.5),
        ),
        TextButton(
          onPressed: onChoose,
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            foregroundColor: AppColors.inkSky,
            textStyle: const TextStyle(fontWeight: FontWeight.w800),
          ),
          child: const Text('Choose my subjects'),
        ),
      ],
    ),
  );
}

/// One plain row that opens something.
class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Icon(icon, size: 21, color: AppColors.textSecondary),
              const SizedBox(width: 14),
              Expanded(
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
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The one thing on this screen that cannot be put back.
///
/// Every lecture the class shared for the subject goes with it, for everybody
/// who joins later. So it says how many, and asks for a tick as well as a tap.
class _RemoveSubjectDialog extends StatefulWidget {
  const _RemoveSubjectDialog({required this.subject, required this.inside});

  final ManagedSubject subject;
  final ({int lectures, int posts}) inside;

  @override
  State<_RemoveSubjectDialog> createState() => _RemoveSubjectDialogState();
}

class _RemoveSubjectDialogState extends State<_RemoveSubjectDialog> {
  bool _understood = false;

  static String _count(int n, String one, String many) =>
      '$n ${n == 1 ? one : many}';

  @override
  Widget build(BuildContext context) {
    final subject = widget.subject;
    final inside = widget.inside;
    final things = [
      if (inside.lectures > 0)
        _count(inside.lectures, 'shared lecture', 'shared lectures'),
      if (inside.posts > 0)
        _count(inside.posts, 'announcement', 'announcements'),
    ].join(' and ');
    final harmless = subject.enrolled == 0 && things.isEmpty;

    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text('Remove ${subject.name}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            harmless
                ? 'Nobody is in it and nothing is shared in it yet, so this '
                      'affects no one.'
                : [
                    if (subject.enrolled > 0)
                      'It comes off the timetable of '
                          '${_count(subject.enrolled, 'student', 'students')}.',
                    if (things.isNotEmpty)
                      'The class loses $things. Phones that already have the '
                          'notes keep them.',
                  ].join(' '),
            style: const TextStyle(color: AppColors.textSecondary, height: 1.5),
          ),
          if (!harmless) ...[
            const SizedBox(height: 10),
            CheckboxListTile(
              value: _understood,
              onChanged: (on) => setState(() => _understood = on ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              activeColor: AppColors.error,
              title: const Text(
                'I know this cannot be undone',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: harmless || _understood
              ? () => Navigator.pop(context, true)
              : null,
          style: FilledButton.styleFrom(backgroundColor: AppColors.error),
          child: const Text('Remove'),
        ),
      ],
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

/// The codes, because handing them out is the thing a CR does most often.
class _CodeCard extends StatelessWidget {
  const _CodeCard({required this.cls});

  final ManagedClass cls;

  Future<void> _send(BuildContext context) async {
    Feel.select();
    try {
      await SharePlus.instance.share(ShareParams(text: cls.invitation));
    } catch (_) {
      if (context.mounted) _copy(context, cls.invitation, 'Message copied');
    }
  }

  static void _copy(BuildContext context, String text, String said) {
    Clipboard.setData(ClipboardData(text: text));
    Feel.done();
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(said)));
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
    decoration: BoxDecoration(
      color: AppColors.primary.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.primary.withValues(alpha: 0.22)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _code(context, 'Class code, for the app', cls.joinCode),
        if (cls.webCode case final web?)
          _code(context, 'Web code, for iPhones and laptops', web),
        const SizedBox(height: 4),
        FilledButton.icon(
          onPressed: () => _send(context),
          icon: const Icon(Icons.send_rounded, size: 17),
          label: Text(
            cls.webCode == null
                ? 'Send it to your class'
                : 'Send both to '
                      'your class',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    ),
  );

  Widget _code(BuildContext context, String label, String code) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.inkCoral,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              code,
              style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w900,
                letterSpacing: 4,
                color: AppColors.primaryDark,
              ),
            ),
          ],
        ),
      ),
      IconButton(
        tooltip: 'Copy the code',
        onPressed: () => _copy(context, code, 'Code copied'),
        icon: const Icon(
          Icons.copy_rounded,
          size: 20,
          color: AppColors.primaryDark,
        ),
      ),
    ],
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
                  '${subject.slots.map((s) => '${weekdayNames[s.weekday]} ${clockTime(s.startMinute)}').join('  ')}'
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

/// A subject of a semester that is over: when it ended, and the two things
/// a CR can still do with it.
class _EndedSubject extends StatelessWidget {
  const _EndedSubject({
    required this.subject,
    required this.onBringBack,
    required this.onRemove,
  });

  final ManagedSubject subject;
  final VoidCallback onBringBack;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 8, left: 10),
    padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                subject.name,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${subject.endedAs} · ${subject.enrolled} '
                '${subject.enrolled == 1 ? 'student' : 'students'}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        TextButton(
          onPressed: onBringBack,
          style: TextButton.styleFrom(foregroundColor: AppColors.primary),
          child: const Text('Bring back'),
        ),
        IconButton(
          tooltip: 'Delete it and its lectures',
          onPressed: onRemove,
          icon: const Icon(
            Icons.delete_outline_rounded,
            size: 20,
            color: AppColors.textMuted,
          ),
        ),
      ],
    ),
  );
}

/// No subjects yet — the first thing a new class needs.
class _NoSubjects extends StatelessWidget {
  const _NoSubjects({required this.onImport, this.newSemester = false});

  final VoidCallback onImport;

  /// The class has just moved on, rather than just been made.
  final bool newSemester;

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
        Text(
          newSemester ? 'Add this semester\'s subjects' : 'Add your subjects',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 7),
        Text(
          newSemester
              ? 'Every course your section takes now, with when and where '
                    'each one meets. Everybody already in the class is '
                    'offered them on their phone and gets in without '
                    'waiting for you.'
              : 'Every course your section takes, with when and where each '
                    'one meets. That becomes the timetable for everyone who '
                    'joins — they never type one.',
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
              formatters: [LengthLimitingTextInputFormatter(80)],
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
