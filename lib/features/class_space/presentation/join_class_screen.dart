import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/user_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/class_models.dart';
import '../data/class_populator.dart';
import '../data/class_server.dart';
import '../data/enrolment_store.dart';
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

class _JoinClassScreenState extends State<JoinClassScreen> {
  List<EnrolledSubject> _mine = EnrolmentStore.cached;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await EnrolmentStore.read();
    if (mounted) {
      setState(() {
        _mine = EnrolmentStore.cached;
        _loading = false;
      });
    }
    if (EnrolmentStore.hasAnyClass) {
      await const ClassPopulator().run();
      if (mounted) setState(() => _mine = EnrolmentStore.cached);
    }
  }

  Future<void> _add() async {
    Feel.select();
    final joined = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const _EnterCodeScreen(),
        settings: const RouteSettings(name: '/class/code'),
      ),
    );
    if (joined == true) await _load();
  }

  /// The classes represented in a list, in a stable order.
  List<String> _classesIn(List<EnrolledSubject> subjects) {
    final seen = <String>{for (final s in subjects) s.className}.toList()
      ..sort();
    return seen;
  }

  Future<void> _drop(EnrolledSubject subject) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Leave ${subject.name}?'),
        content: Text(
          subject.isWaiting
              ? 'You will stop waiting for approval. You can ask again.'
              : 'Its classes come off your timetable and you stop getting '
                    'what the class shares. Lectures you recorded yourself '
                    'are not touched.',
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
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await ClassServer.drop(subject.subjectId);
    // Their timetable, the shared lectures and the announcements go. Anything
    // they recorded themselves in that folder stays — they made it, and
    // taking it away over a membership change would be the app deciding that
    // their own work belonged to the class.
    await ClassPopulator.removeSubject(subject.subjectId);
    await ClassPopulator.forgetWhereWeGotTo();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _mine.where((s) => s.isWaiting).toList();
    final inList = _mine.where((s) => s.isApproved).toList();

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

  String get _when {
    if (subject.slots.isEmpty) return 'No timetable yet';
    return subject.slots
        .map(
          (s) =>
              '${_days[s.weekday]} ${_time(s.startMinute)}'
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
                  subject.isWaiting || subject.slots.isEmpty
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
        'Nothing about your own recordings is shared, ever.',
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
class _EnterCodeScreen extends StatefulWidget {
  const _EnterCodeScreen();

  @override
  State<_EnterCodeScreen> createState() => _EnterCodeScreenState();
}

class _EnterCodeScreenState extends State<_EnterCodeScreen> {
  final _code = TextEditingController();
  late final _name = TextEditingController();

  ClassPreview? _found;
  final _picked = <String>{};
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    UserProfile.name().then((n) {
      if (mounted && _name.text.isEmpty) _name.text = n;
    });
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    if (_busy || _code.text.trim().length < 4) return;
    FocusScope.of(context).unfocus();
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
      await ClassServer.refresh();
      // A CR with the code auto-approves nobody, so usually this finds
      // nothing yet — but when a CR joins their own class, or somebody is
      // approved while the screen is open, their app is already full by the
      // time they get back to Home.
      await const ClassPopulator().run();
      Feel.done();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Asked to join ${result.asked} '
            '${result.asked == 1 ? 'subject' : 'subjects'} in '
            '${result.className}',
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

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    body: SafeArea(
      child: _found == null ? _codeStep() : _subjectsStep(_found!),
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
        maxLength: 8,
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
        ],
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _look(),
        style: const TextStyle(
          fontSize: 30,
          fontWeight: FontWeight.w900,
          letterSpacing: 7,
        ),
        decoration: InputDecoration(
          counterText: '',
          hintText: 'ABC123',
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
          const _Heading('Subjects'),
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
            'Only the ones you actually attend. Each needs your CR to approve '
            'it, and each puts its classes on your timetable.',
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
                  Text(
                    s.name,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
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
