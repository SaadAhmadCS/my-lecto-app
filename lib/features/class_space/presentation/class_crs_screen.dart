import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/class_admin_repo.dart';
import '../data/class_server.dart';
import 'class_message.dart';

/// Who runs the class, and handing somebody else the keys.
///
/// The keys live on a phone. With one CR, a lost phone is a class where nobody
/// can be let in, no quiz can be announced and no room can be changed, on the
/// morning somebody needs exactly that.
class ClassCrsScreen extends StatefulWidget {
  const ClassCrsScreen({super.key, required this.cls});

  final ManagedClass cls;

  @override
  State<ClassCrsScreen> createState() => _ClassCrsScreenState();
}

class _ClassCrsScreenState extends State<ClassCrsScreen> {
  static const _repo = ClassAdminRepo();

  List<({String userId, String name, bool isMe})> _crs = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final crs = await _repo.crsOf(widget.cls.id);
      if (!mounted) return;
      setState(() {
        _crs = crs;
        _loading = false;
        _error = null;
      });
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _crs.isEmpty ? e.message : null;
      });
      if (_crs.isNotEmpty) _say(e.message);
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action, String said) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      Feel.done();
      _say(said);
    } on ClassError catch (e) {
      _say(e.message);
    }
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _add() async {
    final already = {for (final cr in _crs) cr.userId};
    final choices = [
      for (final m in widget.cls.members.entries)
        if (!already.contains(m.key)) (userId: m.key, name: m.value),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    if (choices.isEmpty) {
      _say('Let somebody into the class first. Then you can choose them here.');
      return;
    }
    final picked = await showModalBottomSheet<({String userId, String name})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PickSheet(choices: choices),
    );
    if (picked == null || !mounted) return;

    final sure = await askFirst(
      context,
      title: 'Make ${picked.name} a CR?',
      body:
          'They will be able to do everything you can: let people in, change '
          'the timetable, tell the class things, remove subjects, and choose '
          'who the CRs are.',
      yes: 'Make them a CR',
    );
    if (!sure) return;
    await _run(
      () => _repo.addCr(classId: widget.cls.id, userId: picked.userId),
      '${picked.name} is a CR now. They will find the class in Settings.',
    );
  }

  Future<void> _remove(({String userId, String name, bool isMe}) cr) async {
    final sure = await askFirst(
      context,
      title: 'Take the CR role from ${cr.name}?',
      body:
          'They stay in the class as a student. They can no longer change '
          'anything for everybody else.',
      yes: 'Take it back',
      danger: true,
    );
    if (!sure) return;
    await _run(
      () => _repo.removeCr(classId: widget.cls.id, userId: cr.userId),
      '${cr.name} is no longer a CR',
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
                    title: 'Who runs the class',
                    subtitle: widget.cls.name,
                    showBack: true,
                  ),
                  const SizedBox(height: 18),
                  if (_error != null)
                    ClassMessage(
                      icon: Icons.cloud_off_rounded,
                      title: 'Could not load the CRs',
                      body: _error!,
                      action: 'Try again',
                      onAction: _load,
                    )
                  else ...[
                    for (final cr in _crs)
                      Container(
                        margin: const EdgeInsets.only(bottom: 9),
                        padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                        constraints: const BoxConstraints(minHeight: 56),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                cr.isMe ? '${cr.name} (you)' : cr.name,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (!cr.isMe)
                              TextButton(
                                onPressed: _busy ? null : () => _remove(cr),
                                child: const Text('Remove'),
                              ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                    if (_crs.length == 1) ...[
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.warningBg,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Text(
                          'You are the only CR. If you lose this phone or '
                          'remove the app, nobody can let people in or change '
                          'the timetable. Choose one more person you trust.',
                          style: TextStyle(fontSize: 13, height: 1.55),
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],
                    PrimaryPillButton(
                      label: _busy ? 'Saving…' : 'Add another CR',
                      icon: Icons.person_add_alt_1_rounded,
                      onPressed: _busy ? null : _add,
                    ),
                  ],
                ],
              ),
            ),
    ),
  );
}

/// Picking one person out of a class, with a box to type in because fifty
/// names is a lot of scrolling.
class _PickSheet extends StatefulWidget {
  const _PickSheet({required this.choices});

  final List<({String userId, String name})> choices;

  @override
  State<_PickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends State<_PickSheet> {
  String _typed = '';

  @override
  Widget build(BuildContext context) {
    final wanted = _typed.trim().toLowerCase();
    final shown = [
      for (final c in widget.choices)
        if (c.name.toLowerCase().contains(wanted)) c,
    ];

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        decoration: const BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Choose a CR',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 14),
            if (widget.choices.length > 8) ...[
              TextField(
                onChanged: (text) => setState(() => _typed = text),
                decoration: InputDecoration(
                  hintText: 'Find a name',
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: AppColors.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(15),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Flexible(
              child: shown.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 30),
                      child: Center(child: Text('Nobody by that name')),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: shown.length,
                      itemBuilder: (context, i) => ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                        ),
                        title: Text(
                          shown[i].name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: AppColors.textMuted,
                        ),
                        onTap: () => Navigator.pop(context, shown[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
