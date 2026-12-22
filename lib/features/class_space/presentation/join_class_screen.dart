import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/user_profile.dart';
import '../../../core/di/service_locator.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/local_changes.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/class_admin_repo.dart';
import '../data/class_models.dart';
import '../data/class_offers.dart';
import '../data/class_populator.dart';
import '../data/class_server.dart';
import '../data/enrolment_store.dart';
import '../services/class_sync.dart';
import 'class_field.dart';

/// Joining a class, and seeing what you are in.
///
/// The only class screen a normal student ever opens, so it does three things
/// and stops: show your subjects, let you add a class, let you drop one.
/// Everything the class actually gives you — the timetable, the deadlines,
/// the lecture notes — turns up in the rest of the app on its own. There is
/// deliberately nothing here to come back and check.
class JoinClassScreen extends StatefulWidget {
  const JoinClassScreen({super.key});

  @override
  State<JoinClassScreen> createState() => _JoinClassScreenState();
}

class _JoinClassScreenState extends State<JoinClassScreen>
    with ReloadsOnChange<JoinClassScreen> {
  List<EnrolledSubject> _mine = EnrolmentStore.cached;
  bool _loading = true;

  /// New subjects of their class they could join, and the ones ticked.
  List<ClassOffer> _offers = ClassOffers.showing;
  final Set<String> _picking = {};
  bool _joining = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// The CR let them in, or a new subject turned up, while this was open.
  /// Somebody waiting is often looking at exactly this screen, and it used
  /// to say "waiting" until they left it.
  @override
  Future<void> reload() async {
    await EnrolmentStore.read();
    final offers = await ClassOffers.read();
    if (!mounted) return;
    setState(() {
      _mine = EnrolmentStore.cached;
      _offers = offers;
      _picking.retainAll({for (final o in _offers) o.subjectId});
    });
  }

  Future<void> _load() async {
    await EnrolmentStore.read();
    final offers = await ClassOffers.read();
    if (mounted) {
      setState(() {
        _mine = EnrolmentStore.cached;
        _offers = offers;
        _loading = false;
      });
    }
    if (!EnrolmentStore.hasAnyClass) return;
    final got = await sl<ClassSync>().run();
    if (mounted) {
      setState(() {
        _mine = EnrolmentStore.cached;
        _offers = ClassOffers.showing;
        _picking.retainAll({for (final o in _offers) o.subjectId});
      });
    }
    if (!got.reached && !ClassServer.lostPlace) {
      _say('No answer from your class. This is what your phone already has.');
    }
  }

  Future<void> _add() async {
    Feel.select();
    final joined = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const EnterCodeScreen(),
        settings: const RouteSettings(name: '/class/code'),
      ),
    );
    if (joined == true) await _load();
  }

  /// Join the ticked subjects: no code, and no waiting for anybody already
  /// in the class.
  Future<void> _joinPicked() async {
    if (_joining || _picking.isEmpty) return;
    setState(() => _joining = true);
    try {
      final ids = _picking.toList();
      final result = await ClassServer.enrolMore(ids);
      // So the subjects, their timetable and their lectures are here by the
      // time the message is read.
      await sl<ClassSync>().run();
      Feel.done();
      if (!mounted) return;
      final waiting = result.asked - result.letIn;
      _say(
        result.asked == 0
            ? 'Those subjects are not on offer any more. Pull down to check.'
            : waiting == 0
            ? 'You are in ${result.letIn} '
                  '${result.letIn == 1 ? 'subject' : 'subjects'}. Their '
                  'timetable is on your phone.'
            : result.letIn == 0
            ? 'Asked to join. Your CR has to let you in, because you left '
                  'or were taken out of ${waiting == 1 ? 'it' : 'them'} before.'
            : 'You are in ${result.letIn}. $waiting '
                  '${waiting == 1 ? 'waits' : 'wait'} for your CR.',
      );
      setState(() {
        _picking.clear();
        _mine = EnrolmentStore.cached;
        _offers = ClassOffers.showing;
      });
    } on ClassError catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  /// None of the ones left are theirs.
  Future<void> _notMine() async {
    final ids = [for (final o in _offers) o.subjectId];
    await ClassOffers.notMine(ids);
    if (!mounted) return;
    setState(() {
      _offers = ClassOffers.showing;
      _picking.clear();
    });
    _say('Hidden. You can still join one with the class code.');
  }

  /// The classes represented in a list, in a stable order.
  List<String> _classesIn(List<EnrolledSubject> subjects) {
    final seen = <String>{for (final s in subjects) s.className}.toList()
      ..sort();
    return seen;
  }

  Future<void> _drop(EnrolledSubject subject) async {
    final choice = await showDialog<({bool notes})>(
      context: context,
      builder: (_) => _LeaveDialog(subject: subject),
    );
    if (choice == null) return;
    try {
      await ClassServer.drop(subject.subjectId);
    } on ClassError catch (e) {
      _say(e.message);
      return;
    }
    await ClassPopulator.removeSubject(subject.subjectId, notes: choice.notes);
    await sl<ClassSync>().left();
    if (mounted) setState(() => _mine = EnrolmentStore.cached);
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _mine.where((s) => s.isWaiting).toList();
    final inList = _mine.where((s) => s.isApproved && !s.isEnded).toList();
    // Last semester's, and before: still theirs, with every lecture, but not
    // what they take now.
    final ended = _mine.where((s) => s.isApproved && s.isEnded).toList();
    final endedAs = <String>{for (final s in ended) s.endedAs!}.toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                  children: [
                    PageTitle(
                      title: _mine.isEmpty
                          ? 'Join your class'
                          : 'Your subjects',
                      subtitle: _mine.isEmpty
                          ? 'Ask your CR for the code'
                          : 'What your class fills in for you',
                      showBack: true,
                    ),
                    const SizedBox(height: 18),

                    if (ClassServer.lostPlace) ...[
                      _LostPlace(onJoin: _add),
                      const SizedBox(height: 18),
                    ],

                    if (_offers.isNotEmpty) ...[
                      _Offers(
                        offers: _offers,
                        picked: _picking,
                        busy: _joining,
                        onToggle: (id) => setState(() {
                          if (!_picking.remove(id)) _picking.add(id);
                        }),
                        onAll: () => setState(
                          () => _picking.addAll([
                            for (final o in _offers) o.subjectId,
                          ]),
                        ),
                        onJoin: _joinPicked,
                        onNotMine: _notMine,
                      ),
                      const SizedBox(height: 22),
                    ],

                    if (_mine.isEmpty)
                      _Explain(onJoin: _add)
                    else ...[
                      if (waiting.isNotEmpty) ...[
                        const _Heading('Waiting for your CR'),
                        for (final s in waiting)
                          _SubjectRow(
                            subject: s,
                            showClass: true,
                            onDrop: () => _drop(s),
                          ),
                        const SizedBox(height: 8),
                        Text(
                          'A CR has to let you in. Until then these are not on '
                          'your timetable.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: AppColors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 22),
                      ],

                      // Grouped by class. Somebody taking four courses with
                      // BCS-6A and two with BAI-5D sees one list of six
                      // otherwise, and cannot tell which CR to chase about
                      // which subject.
                      for (final className in _classesIn(inList)) ...[
                        _Heading(
                          _classesIn(inList).length == 1 ? 'In' : className,
                        ),
                        for (final s in inList.where(
                          (s) => s.className == className,
                        ))
                          _SubjectRow(subject: s, onDrop: () => _drop(s)),
                        const SizedBox(height: 18),
                      ],

                      for (final label in endedAs) ...[
                        _Heading('Past · $label'),
                        for (final s in ended.where((s) => s.endedAs == label))
                          _SubjectRow(subject: s, onDrop: () => _drop(s)),
                        const SizedBox(height: 18),
                      ],

                      const SizedBox(height: 4),
                      OutlinedButton.icon(
                        onPressed: _add,
                        icon: const Icon(Icons.add_rounded, size: 19),
                        label: const Text('Join another class'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 15),
                          side: const BorderSide(color: AppColors.border),
                          foregroundColor: AppColors.textPrimary,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Taking a course your class has not set up? Add it '
                        'yourself from Subjects — it works the same, it is '
                        'just yours alone.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}

/// New subjects of their class, to tick and join in one go.
///
/// Nothing is ticked to begin with. Which courses somebody takes is the one
/// thing the app cannot guess, and electives differ inside one section.
class _Offers extends StatelessWidget {
  const _Offers({
    required this.offers,
    required this.picked,
    required this.busy,
    required this.onToggle,
    required this.onAll,
    required this.onJoin,
    required this.onNotMine,
  });

  final List<ClassOffer> offers;
  final Set<String> picked;
  final bool busy;
  final ValueChanged<String> onToggle;
  final VoidCallback onAll;
  final VoidCallback onJoin;
  final VoidCallback onNotMine;

  @override
  Widget build(BuildContext context) {
    final classes = {for (final o in offers) o.className};
    final n = picked.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
      decoration: BoxDecoration(
        color: AppColors.tintSky,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            classes.length == 1
                ? 'New in ${classes.first}'
                : 'New in your classes',
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w900,
              color: AppColors.inkSky,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Tick the ones you take. You are already in the class, so you '
            'get in straight away.',
            style: TextStyle(fontSize: 12.5, height: 1.45),
          ),
          const SizedBox(height: 8),
          for (final o in offers)
            CheckboxListTile(
              value: picked.contains(o.subjectId),
              onChanged: busy ? null : (_) => onToggle(o.subjectId),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              activeColor: AppColors.inkSky,
              title: Text(
                o.name,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: o.teacher == null && !o.isLab
                  ? null
                  : Text(
                      [o.teacher, if (o.isLab) 'lab'].nonNulls.join(' · '),
                      style: const TextStyle(fontSize: 12),
                    ),
            ),
          const SizedBox(height: 6),
          PrimaryPillButton(
            label: busy
                ? 'Joining…'
                : n == 0
                ? 'Tick the ones you take'
                : 'Join $n ${n == 1 ? 'subject' : 'subjects'}',
            icon: Icons.check_rounded,
            height: 50,
            onPressed: busy || n == 0 ? null : onJoin,
          ),
          Row(
            children: [
              if (picked.length < offers.length)
                TextButton(
                  onPressed: busy ? null : onAll,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.inkSky,
                  ),
                  child: const Text('Tick all'),
                ),
              const Spacer(),
              TextButton(
                onPressed: busy ? null : onNotMine,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                ),
                child: const Text('None of these are mine'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Are you sure, and what about the notes.
///
/// The notes stay unless they say otherwise. People leave a subject because
/// the course has finished, which is a week before they need its notes most.
class _LeaveDialog extends StatefulWidget {
  const _LeaveDialog({required this.subject});

  final EnrolledSubject subject;

  @override
  State<_LeaveDialog> createState() => _LeaveDialogState();
}

class _LeaveDialogState extends State<_LeaveDialog> {
  bool _notes = false;

  @override
  Widget build(BuildContext context) {
    final waiting = widget.subject.isWaiting;

    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text('Leave ${widget.subject.name}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            waiting
                ? 'You will stop waiting for approval. You can ask again.'
                : 'Its classes come off your timetable and nothing new from '
                      'the class arrives. The notes you already have stay.',
            style: const TextStyle(color: AppColors.textSecondary, height: 1.5),
          ),
          if (!waiting) ...[
            const SizedBox(height: 10),
            CheckboxListTile(
              value: _notes,
              onChanged: (on) => setState(() => _notes = on ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              activeColor: AppColors.error,
              title: const Text(
                'Also delete the notes my class shared',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Lectures you recorded yourself are never deleted.',
                style: TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (notes: _notes)),
          style: FilledButton.styleFrom(backgroundColor: AppColors.error),
          child: const Text('Leave'),
        ),
      ],
    );
  }
}

/// The server no longer knows this phone.
class _LostPlace extends StatelessWidget {
  const _LostPlace({required this.onJoin});

  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.warningBg,
      borderRadius: BorderRadius.circular(17),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Your class does not recognise this phone',
          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        const Text(
          'Nothing you have is lost. Type the class code again and ask your '
          'CR to let you in, and new lectures will start arriving again.',
          style: TextStyle(
            fontSize: 12.5,
            height: 1.5,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: onJoin,
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            foregroundColor: AppColors.primary,
            textStyle: const TextStyle(fontWeight: FontWeight.w800),
          ),
          child: const Text('Type the class code'),
        ),
      ],
    ),
  );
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

/// One subject, with where and when it meets if the CR has said.
class _SubjectRow extends StatelessWidget {
  const _SubjectRow({
    required this.subject,
    required this.onDrop,
    this.showClass = false,
  });

  final EnrolledSubject subject;
  final VoidCallback onDrop;

  /// Name the class on the row itself. Used in the waiting list, which is not
  /// grouped — somebody waiting on two different CRs needs to know which.
  final bool showClass;

  String get _when {
    if (subject.slots.isEmpty) return 'No timetable yet';
    return subject.slots
        .map(
          (s) =>
              '${weekdayNames[s.weekday]} ${clockTime(s.startMinute)}'
              '${s.room == null ? '' : ' · ${s.room}'}',
        )
        .join('   ');
  }

  @override
  Widget build(BuildContext context) {
    final tint = Color(
      int.tryParse(subject.color.replaceFirst('#', '0xFF')) ?? 0xFF6366F1,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.fromLTRB(14, 13, 6, 13),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 38,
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
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        subject.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (subject.isRecorder)
                      const _Tag('You record', AppColors.inkMint),
                    if (subject.isCr) const _Tag('CR', AppColors.primary),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  // Under its "Past · BCS-6A" heading the class's new name
                  // ("BCS-7A") read as if the subject belonged to it.
                  subject.isEnded
                      ? 'Finished · lectures kept on your phone'
                      : subject.isWaiting || subject.slots.isEmpty
                      ? subject.className
                      : showClass
                      ? '${subject.className} · $_when'
                      : _when,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onDrop,
            icon: Icon(Icons.more_horiz_rounded, color: AppColors.textMuted),
            tooltip: 'Leave this subject',
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.label, this.tint);

  final String label;
  final Color tint;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(left: 7),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: tint.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 9.5,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.3,
        color: tint,
      ),
    ),
  );
}

/// What a class is for, for somebody who is not in one.
class _Explain extends StatelessWidget {
  const _Explain({required this.onJoin});

  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: 10),
      for (final (icon, title, body) in const [
        (
          Icons.event_available_rounded,
          'Your timetable, already filled in',
          'Your CR enters it once. Your classes, rooms and reminders come '
              'from that — you never type a timetable.',
        ),
        (
          Icons.task_alt_rounded,
          'Deadlines you cannot miss',
          'When your CR posts an assignment or a quiz it appears in your '
              'tasks, dated, with the instructions attached.',
        ),
        (
          Icons.menu_book_rounded,
          'The lecture you missed',
          'A few classmates record and run it through their AI. Everyone '
              'gets the notes, with their name on them.',
        ),
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, size: 20, color: AppColors.primary),
              ),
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
            ],
          ),
        ),
      const SizedBox(height: 8),
      PrimaryPillButton(
        label: 'I have a code',
        icon: Icons.key_rounded,
        onPressed: onJoin,
      ),
      const SizedBox(height: 14),
      Text(
        'Your recordings never leave this phone. Notes are shared only when '
        'you choose to.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------
// Entering the code, then ticking what you take
// ---------------------------------------------------------------------------

/// Two steps: the code, then the subjects.
///
/// Split because they are different questions. The code is something they were
/// given and type in; the subjects are a decision only they can make, and
/// putting both on one screen means a wall of checkboxes appearing under a
/// text field as a surprise.
class EnterCodeScreen extends StatefulWidget {
  const EnterCodeScreen({super.key, this.code});

  /// Already known, for a CR joining the class they run.
  final String? code;

  @override
  State<EnterCodeScreen> createState() => _EnterCodeScreenState();
}

class _EnterCodeScreenState extends State<EnterCodeScreen> {
  late final _code = TextEditingController(text: widget.code ?? '');
  final _name = TextEditingController();

  ClassPreview? _found;
  final _picked = <String>{};
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    UserProfile.name().then((n) {
      if (mounted && _name.text.isEmpty) setState(() => _name.text = n);
    });
    if (widget.code != null) _look();
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    if (_busy || _code.text.trim().length < 4) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final found = await ClassServer.lookUp(_code.text);
      Feel.done();
      if (!mounted) return;
      setState(() {
        _found = found;
        _busy = false;
        // Nothing pre-ticked. Which courses somebody takes is the one thing
        // the app cannot guess, and a wrong guess left ticked is a subject
        // they get reminders for all term.
        _picked.clear();
      });
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  Future<void> _join() async {
    final found = _found;
    if (_busy || found == null || _picked.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ClassServer.enrol(
        code: _code.text,
        subjectIds: _picked.toList(),
        name: _name.text,
      );
      // Their name for the class is the one Home greets them by, unless they
      // already gave the app one. It asked again on Home before.
      if ((await UserProfile.name()).isEmpty) {
        await UserProfile.setName(_name.text);
      }
      await _letMyselfIn(await ClassServer.refresh());
      // Usually nothing has arrived yet, because the CR has not looked. When
      // they have, the app is already full by the time Home is back.
      await sl<ClassSync>().run();
      Feel.done();
      if (!mounted) return;
      final subjects =
          '${result.asked} ${result.asked == 1 ? 'subject' : 'subjects'} in '
          '${result.className}';
      final waiting = EnrolmentStore.waiting
          .where((s) => _picked.contains(s.subjectId))
          .length;
      final letIn = result.asked - waiting;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            waiting == 0
                ? 'You are in $subjects'
                : letIn <= 0
                ? 'Asked to join $subjects. Your CR has to let you in.'
                : 'You are in $letIn of them. $waiting '
                      '${waiting == 1 ? 'waits' : 'wait'} for your CR.',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  /// A CR does not wait at their own door.
  Future<void> _letMyselfIn(List<EnrolledSubject> mine) async {
    final own = [
      for (final s in mine)
        if (s.isWaiting && s.isCr) s.subjectId,
    ];
    if (own.isEmpty) return;
    try {
      await const ClassAdminRepo().letMyselfIn(own);
    } on ClassError {
      // Then they are in the list of people waiting, with everybody else.
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Back from the subjects is back to the code, to try another one.
    canPop: _found == null || widget.code != null,
    onPopInvokedWithResult: (left, _) {
      if (!left) setState(() => _found = null);
    },
    child: Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: _found != null
            ? _subjectsStep(_found!)
            : _busy && widget.code != null
            ? const Center(child: CircularProgressIndicator())
            : _codeStep(),
      ),
    ),
  );

  Widget _codeStep() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
    children: [
      const PageTitle(
        title: 'Your class code',
        subtitle: 'Six letters and numbers, from your CR',
        showBack: true,
      ),
      const SizedBox(height: 24),
      TextField(
        controller: _code,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        textAlign: TextAlign.center,
        inputFormatters: [
          // Before the length is cut, so that a code pasted with a space in
          // the middle of it does not lose its last letter.
          FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
          LengthLimitingTextInputFormatter(8),
        ],
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _look(),
        style: const TextStyle(
          fontSize: 30,
          fontWeight: FontWeight.w900,
          letterSpacing: 7,
        ),
        decoration: InputDecoration(
          hintText: 'ABC234',
          hintStyle: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w900,
            letterSpacing: 7,
            color: AppColors.textMuted.withValues(alpha: 0.4),
          ),
          filled: true,
          fillColor: AppColors.surface,
          contentPadding: const EdgeInsets.symmetric(vertical: 22),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: const BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: const BorderSide(color: AppColors.primary, width: 1.8),
          ),
        ),
      ),
      if (_error != null) ...[
        const SizedBox(height: 16),
        Text(
          _error!,
          textAlign: TextAlign.center,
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
        label: _busy ? 'Looking…' : 'Find my class',
        onPressed: _code.text.trim().length < 4 || _busy ? null : _look,
      ),
      const SizedBox(height: 18),
      Text(
        'There is no email and no password. The code is the whole of it.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, height: 1.5, color: AppColors.textMuted),
      ),
    ],
  );

  Widget _subjectsStep(ClassPreview found) {
    final offered = found.onOffer;
    final already = found.subjects.where((s) => s.status != null).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      children: [
        PageTitle(
          title: found.name,
          subtitle: offered.isEmpty
              ? 'You have already asked for everything here'
              : 'Tick the subjects you take',
          showBack: true,
          onBack: widget.code != null
              ? null
              : () => setState(() => _found = null),
        ),
        const SizedBox(height: 18),

        ClassField(
          controller: _name,
          label: 'Your name',
          hint: 'What your classmates call you',
          help: 'Shown to your class, and on any notes you share.',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 24),

        if (offered.isNotEmpty) ...[
          Row(
            children: [
              const Expanded(child: _Heading('Subjects')),
              // Most of a section takes everything it is offered, and ticking
              // eleven boxes is how the eleventh gets missed.
              TextButton(
                onPressed: () {
                  Feel.tap();
                  setState(() {
                    final all = {for (final s in offered) s.id};
                    _picked.containsAll(all)
                        ? _picked.clear()
                        : _picked.addAll(all);
                  });
                },
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  textStyle: const TextStyle(fontWeight: FontWeight.w800),
                ),
                child: Text(
                  _picked.length == offered.length
                      ? 'Untick all'
                      : 'I take all of them',
                ),
              ),
            ],
          ),
          for (final s in offered)
            _Pick(
              offer: s,
              picked: _picked.contains(s.id),
              onTap: () {
                Feel.tap();
                setState(() {
                  _picked.contains(s.id)
                      ? _picked.remove(s.id)
                      : _picked.add(s.id);
                });
              },
            ),
          const SizedBox(height: 8),
          Text(
            found.member
                ? 'Only the ones you actually attend. You are already in this '
                      'class, so you get in straight away, and each puts its '
                      'classes on your timetable.'
                : 'Only the ones you actually attend. Each needs your CR to '
                      'approve it, and each puts its classes on your timetable.',
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: AppColors.textMuted,
            ),
          ),
        ],

        if (already.isNotEmpty) ...[
          const SizedBox(height: 22),
          const _Heading('Already asked for'),
          for (final s in already)
            Padding(
              padding: const EdgeInsets.only(bottom: 7, left: 4),
              child: Row(
                children: [
                  Icon(
                    s.status == EnrolmentStatus.approved
                        ? Icons.check_circle_rounded
                        : Icons.hourglass_empty_rounded,
                    size: 15,
                    color: s.status == EnrolmentStatus.approved
                        ? AppColors.inkMint
                        : AppColors.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.name,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],

        if (found.subjects.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Text(
              'Your CR has not added the subjects yet. Ask them to, and try '
              'this code again.',
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: AppColors.textSecondary,
              ),
            ),
          ),

        if (_error != null) ...[
          const SizedBox(height: 16),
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

        if (offered.isNotEmpty) ...[
          const SizedBox(height: 26),
          PrimaryPillButton(
            label: _busy
                ? 'Asking…'
                : _picked.isEmpty
                ? 'Pick your subjects'
                : 'Ask to join ${_picked.length}',
            onPressed: _picked.isEmpty || _busy || _name.text.trim().isEmpty
                ? null
                : _join,
          ),
        ],
      ],
    );
  }
}

/// One subject with a tick box, sized to be hit while walking.
class _Pick extends StatelessWidget {
  const _Pick({required this.offer, required this.picked, required this.onTap});

  final SubjectOffer offer;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Material(
      color: picked
          ? AppColors.primary.withValues(alpha: 0.08)
          : AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: picked ? AppColors.primary : AppColors.border,
              width: picked ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: Motion.fast,
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: picked ? AppColors.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: picked ? AppColors.primary : AppColors.borderStrong,
                    width: 1.6,
                  ),
                ),
                child: picked
                    ? const Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: Colors.white,
                      )
                    : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      offer.name,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (offer.teacher != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        offer.teacher!,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (offer.isLab)
                Text(
                  'LAB',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.5,
                    color: AppColors.textMuted,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
