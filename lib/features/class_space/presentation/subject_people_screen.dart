import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../data/class_admin_repo.dart';
import '../data/class_server.dart';
import 'class_message.dart';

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
  String? _error;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final people = await _repo.peopleIn(widget.subjectId);
      if (!mounted) return;
      setState(() {
        _people = people;
        _loading = false;
        _error = null;
      });
    } on ClassError catch (e) {
      // Not an empty list. "Nobody has asked yet" shown to a CR with twelve
      // people waiting sends the wrong message to twelve people.
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _people.isEmpty ? e.message : null;
      });
      if (_people.isNotEmpty) _say(e.message);
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _act(
    String who,
    Future<void> Function() action, {
    required String said,
  }) async {
    if (_busy != null) return;
    setState(() => _busy = who);
    try {
      await action();
      Feel.done();
      _say(said);
    } on ClassError catch (e) {
      _say(e.message);
    }
    await _load();
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _approveAll(List<Classmate> waiting) async {
    final sure = await askFirst(
      context,
      title: 'Let in all ${waiting.length}?',
      body:
          'Everybody waiting for ${widget.subjectName} gets the timetable, '
          'the deadlines and the shared notes for it.',
      yes: 'Let them in',
    );
    if (!sure) return;
    await _act(
      'all',
      () => _repo.approveWaiting(
        subjectIds: [widget.subjectId],
        userIds: [for (final p in waiting) p.userId],
      ),
      said: '${waiting.length} people are in',
    );
  }

  Future<void> _remove(Classmate person) async {
    final sure = await askFirst(
      context,
      title: person.isWaiting
          ? 'Turn down ${person.name}?'
          : 'Remove ${person.name}?',
      body: person.isWaiting
          ? 'They will not be let into this subject. They can ask again.'
          : 'It comes off their timetable and they stop getting what the '
                'class shares for it. The notes they have stay with them.',
      yes: person.isWaiting ? 'Turn down' : 'Remove',
      danger: true,
    );
    if (!sure) return;
    await _act(
      person.userId,
      () => _repo.remove(person),
      said: person.isWaiting
          ? '${person.name} was turned down'
          : '${person.name} is out of ${widget.subjectName}',
    );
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
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                children: _error != null
                    ? [
                        ClassMessage(
                          icon: Icons.cloud_off_rounded,
                          title: 'Could not load the list',
                          body: _error!,
                          action: 'Try again',
                          onAction: _load,
                        ),
                      ]
                    : [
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
                                icon: const Icon(
                                  Icons.done_all_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  _busy == 'all'
                                      ? 'Letting them in…'
                                      : 'Let in all ${waiting.length}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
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
                                person.userId,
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
                                person.userId,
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
