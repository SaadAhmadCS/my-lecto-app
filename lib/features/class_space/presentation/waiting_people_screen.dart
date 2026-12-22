import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../data/class_admin_repo.dart';
import '../data/class_models.dart';
import '../data/class_server.dart';
import 'class_message.dart';

/// Everybody at the door, once each.
///
/// The first morning of a class is forty people asking for eleven subjects
/// apiece. Answered one subject at a time that is hundreds of taps, and a CR
/// who gives up half way leaves some of the class outside without knowing it.
class WaitingPeopleScreen extends StatefulWidget {
  const WaitingPeopleScreen({super.key, required this.cls});

  final ManagedClass cls;

  @override
  State<WaitingPeopleScreen> createState() => _WaitingPeopleScreenState();
}

class _WaitingPeopleScreenState extends State<WaitingPeopleScreen> {
  static const _repo = ClassAdminRepo();
  static const _everyone = '*';

  List<Applicant> _people = const [];
  bool _loading = true;
  String? _error;

  /// Who is being let in at the moment, or [_everyone].
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final people = await _repo.waitingFor(widget.cls.subjects);
      if (!mounted) return;
      setState(() {
        _people = people;
        _loading = false;
        _error = null;
      });
    } on ClassError catch (e) {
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

  Future<void> _run(
    String who,
    Future<void> Function() action,
    String said,
  ) async {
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

  Future<void> _letIn(List<Applicant> people) => _run(
    people.length == 1 ? people.first.userId : _everyone,
    () => _repo.approveWaiting(
      subjectIds: [for (final s in widget.cls.subjects) s.id],
      userIds: [for (final p in people) p.userId],
    ),
    people.length == 1
        ? '${people.first.name} is in'
        : '${people.length} people are in',
  );

  Future<void> _refuse(Applicant person) async {
    final sure = await askFirst(
      context,
      title: 'Turn down ${person.name}?',
      body:
          'They are not let into any of the ${person.subjects.length} '
          '${person.subjects.length == 1 ? 'subject' : 'subjects'} they asked '
          'for. They can ask again.',
      yes: 'Turn down',
      danger: true,
    );
    if (!sure) return;
    await _run(
      person.userId,
      () => _repo.refuse(person),
      '${person.name} was turned down',
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    body: SafeArea(
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                children: [
                  PageTitle(
                    title: _error != null
                        ? 'Who is waiting'
                        : _people.isEmpty
                        ? 'Everybody is in'
                        : '${_people.length} waiting',
                    subtitle: _error != null || _people.isEmpty
                        ? widget.cls.name
                        : 'They see nothing of the class until you let them '
                              'in',
                    showBack: true,
                  ),
                  const SizedBox(height: 18),
                  if (_error != null)
                    ClassMessage(
                      icon: Icons.cloud_off_rounded,
                      title: 'Could not load the list',
                      body: _error!,
                      action: 'Try again',
                      onAction: _load,
                    )
                  else if (_people.isEmpty)
                    const ClassMessage(
                      icon: Icons.check_circle_rounded,
                      title: 'Nobody is waiting',
                      body:
                          'When somebody types your class code they turn up '
                          'here. Pull down to look again.',
                    )
                  else ...[
                    if (_people.length > 1) ...[
                      FilledButton.icon(
                        onPressed: _busy == null
                            ? () => _letIn([..._people])
                            : null,
                        icon: const Icon(Icons.done_all_rounded, size: 18),
                        label: Text(
                          _busy == _everyone
                              ? 'Letting them in…'
                              : 'Let in all ${_people.length}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(15),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Read the names first. Anybody with the code can ask.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    for (final person in _people)
                      _PersonCard(
                        person: person,
                        of: widget.cls.subjects.length,
                        sameName: ClassAdminRepo.namesake(
                          person,
                          widget.cls.members,
                        ),
                        busy: _busy == person.userId || _busy == _everyone,
                        onLetIn: () => _letIn([person]),
                        onRefuse: () => _refuse(person),
                      ),
                  ],
                ],
              ),
            ),
    ),
  );
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({
    required this.person,
    required this.of,
    required this.sameName,
    required this.busy,
    required this.onLetIn,
    required this.onRefuse,
  });

  final Applicant person;

  /// How many subjects the class has.
  final int of;

  /// Somebody of this name is in the class already.
  final bool sameName;
  final bool busy;
  final VoidCallback onLetIn;
  final VoidCallback onRefuse;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.fromLTRB(16, 13, 10, 13),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(17),
      border: Border.all(color: AppColors.border),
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
              const SizedBox(height: 3),
              Text(
                '${person.subjects.length == of && of > 1 ? 'All $of subjects' : person.subjects.map((s) => s.name).join(', ')}'
                ' · asked ${agoFrom(person.requestedAt)}',
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: AppColors.textSecondary,
                ),
              ),
              if (sameName) ...[
                const SizedBox(height: 6),
                const Text(
                  'Somebody with this name is in already. If they changed '
                  'phones, let this one in and remove the old one.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    fontWeight: FontWeight.w600,
                    color: AppColors.warning,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 6),
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else ...[
          IconButton(
            onPressed: onRefuse,
            icon: const Icon(Icons.close_rounded, color: AppColors.textMuted),
            tooltip: 'Turn down ${person.name}',
          ),
          FilledButton(
            onPressed: onLetIn,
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
