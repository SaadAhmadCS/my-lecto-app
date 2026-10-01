import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../data/class_admin_repo.dart';
import '../data/class_server.dart';

/// Who takes this subject, and who is waiting to.
///
/// Requests sit at the top with how long they have been waiting, because the
/// price of approving by hand is a student locked out of their own class
/// before a lecture. A CR should see that somebody has been waiting an hour
/// without hunting for it.
class SubjectPeopleScreen extends StatefulWidget {
  const SubjectPeopleScreen({
    super.key,
    required this.subjectId,
    required this.subjectName,
  });

  final String subjectId;
  final String subjectName;

  @override
  State<SubjectPeopleScreen> createState() => _SubjectPeopleScreenState();
}

class _SubjectPeopleScreenState extends State<SubjectPeopleScreen> {
  static const _repo = ClassAdminRepo();

  List<Classmate> _people = const [];
  bool _loading = true;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final people = await _repo.peopleIn(widget.subjectId);
    if (!mounted) return;
    setState(() {
      _people = people;
      _loading = false;
    });
  }

  Future<void> _act(
    Classmate person,
    Future<void> Function() action, {
    String? said,
  }) async {
    setState(() => _busy = person.userId);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      Feel.done();
      await _load();
      if (said != null && mounted) {
        messenger.showSnackBar(SnackBar(content: Text(said)));
      }
    } on ClassError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _approveAll(List<Classmate> waiting) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Let in all ${waiting.length}?'),
        content: Text(
          'Everybody waiting for ${widget.subjectName} gets the timetable, '
          'the deadlines and the shared notes for it.',
          style: TextStyle(color: AppColors.textSecondary, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Let them in'),
          ),
        ],
      ),
    );
    if (sure != true) return;

    setState(() => _busy = 'all');
    try {
      // One at a time rather than in a batch: if the fourth fails, the first
      // three are still in, which is better than all forty being refused
      // because of one bad row.
      for (final person in waiting) {
        await _repo.approve(person);
      }
      Feel.done();
    } on ClassError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    await _load();
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _remove(Classmate person) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          person.isWaiting
              ? 'Turn down ${person.name}?'
              : 'Remove ${person.name}?',
        ),
        content: Text(
          person.isWaiting
              ? 'They will not be let into this subject. They can ask again.'
              : 'It comes off their timetable and they stop getting what the '
                    'class shares for it.',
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
            child: Text(person.isWaiting ? 'Turn down' : 'Remove'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await _act(person, () => _repo.remove(person));
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _people.where((p) => p.isWaiting).toList();
    final inList = _people.where((p) => !p.isWaiting).toList();
    final recorders = inList.where((p) => p.isRecorder).length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(widget.subjectName)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                children: [
                  PageTitle(
                    title: waiting.isEmpty
                        ? '${inList.length} '
                              '${inList.length == 1 ? 'student' : 'students'}'
                        : '${waiting.length} waiting',
                    subtitle: waiting.isEmpty
                        ? recorders == 0
                              ? 'Nobody is recording this subject yet'
                              : '$recorders '
                                    '${recorders == 1 ? 'person records' : 'people record'} '
                                    'this subject'
                        : 'They see nothing of this subject until you let '
                              'them in',
                  ),
                  const SizedBox(height: 18),

                  if (waiting.isNotEmpty) ...[
                    if (waiting.length > 1) ...[
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _busy == null
                              ? () => _approveAll(waiting)
                              : null,
                          icon: const Icon(Icons.done_all_rounded, size: 18),
                          label: Text(
                            _busy == 'all'
                                ? 'Letting them in…'
                                : 'Let in all ${waiting.length}',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(15),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    for (final person in waiting)
                      _WaitingRow(
                        person: person,
                        busy: _busy == person.userId || _busy == 'all',
                        onApprove: () => _act(
                          person,
                          () => _repo.approve(person),
                          said: '${person.name} is in',
                        ),
                        onRefuse: () => _remove(person),
                      ),
                    const SizedBox(height: 24),
                  ],

                  if (inList.isNotEmpty) ...[
                    const _Heading('In this subject'),
                    if (recorders == 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          'Pick two or three to record. They record the '
                          'lecture, run it through their own AI, paste it '
                          'back — and everyone here gets it.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    for (final person in inList)
                      _MemberRow(
                        person: person,
                        busy: _busy == person.userId,
                        onRecorder: (on) => _act(
                          person,
                          () => _repo.setRecorder(person, on),
                          said: on
                              ? '${person.name} records ${widget.subjectName}'
                              : '${person.name} no longer records it',
                        ),
                        onRemove: () => _remove(person),
                      ),
                  ],

                  if (_people.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 30),
                      child: Column(
                        children: [
                          Icon(
                            Icons.person_add_alt_rounded,
                            size: 34,
                            color: AppColors.textMuted,
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Nobody has asked yet',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            'Share the class code with your section and they '
                            'will turn up here.',
                            textAlign: TextAlign.center,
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

class _WaitingRow extends StatelessWidget {
  const _WaitingRow({
    required this.person,
    required this.busy,
    required this.onApprove,
    required this.onRefuse,
  });

  final Classmate person;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onRefuse;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
    decoration: BoxDecoration(
      color: AppColors.primary.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(17),
      border: Border.all(color: AppColors.primary.withValues(alpha: 0.26)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                person.name,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'asked ${person.waitingFor}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 18),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else ...[
          IconButton(
            onPressed: onRefuse,
            icon: Icon(Icons.close_rounded, color: AppColors.textMuted),
            tooltip: 'Turn down',
          ),
          FilledButton(
            onPressed: onApprove,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
            child: const Text(
              'Let in',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
          ),
        ],
      ],
    ),
  );
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.person,
    required this.busy,
    required this.onRecorder,
    required this.onRemove,
  });

  final Classmate person;
  final bool busy;
  final ValueChanged<bool> onRecorder;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  person.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (person.isRecorder)
                Container(
                  margin: const EdgeInsets.only(left: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.inkMint.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'RECORDS',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.4,
                      color: AppColors.inkMint,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14),
            child: SizedBox(
              width: 17,
              height: 17,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert_rounded, color: AppColors.textMuted),
            onSelected: (value) {
              Feel.select();
              switch (value) {
                case 'recorder':
                  onRecorder(!person.isRecorder);
                case 'remove':
                  onRemove();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'recorder',
                child: Text(
                  person.isRecorder
                      ? 'Stop them recording'
                      : 'Make them a recorder',
                ),
              ),
              const PopupMenuItem(
                value: 'remove',
                child: Text('Remove from subject'),
              ),
            ],
          ),
      ],
    ),
  );
}
