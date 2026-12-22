import 'package:flutter/material.dart';

import '../../../../core/errors/error_messages.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/motion.dart';
import '../../../../shared/widgets/page_title.dart';
import '../../../../shared/widgets/primary_pill_button.dart';
import '../../data/services/audio_cleanup_service.dart';

/// Getting the phone's space back without losing any lectures.
///
/// A term of audio is several gigabytes, and on a cheap phone that is the
/// difference between recording tomorrow's lecture and not. Once the notes
/// are made, the audio has done its job — the notes, the tasks, the quizzes
/// and the transcript are what anybody actually goes back to.
///
/// The one thing this screen is careful about: a lecture whose notes do not
/// exist yet is never offered, because its audio is the only copy of it.
class FreeSpaceScreen extends StatefulWidget {
  const FreeSpaceScreen({super.key});

  @override
  State<FreeSpaceScreen> createState() => _FreeSpaceScreenState();
}

class _FreeSpaceScreenState extends State<FreeSpaceScreen> {
  static const _service = AudioCleanupService();

  List<FreeableLecture> _lectures = const [];
  ({int bytes, int lectures}) _needed = (bytes: 0, lectures: 0);
  bool _loading = true;
  String? _busy;

  /// Why the list could not be read. A spinner that never ends was all a
  /// student saw before.
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final lectures = await _service.freeable();
      final needed = await _service.stillNeeded();
      if (!mounted) return;
      setState(() {
        _lectures = lectures;
        _needed = needed;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = ErrorMessages.from(e, action: 'see what can be freed');
      });
    }
  }

  /// Runs one clean-up, and whatever happens, lets go of the spinner.
  Future<T?> _freeing<T>(String busy, Future<T> Function() work) async {
    setState(() => _busy = busy);
    try {
      return await work();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorMessages.from(e, action: 'free the space')),
          ),
        );
      }
      return null;
    } finally {
      await _load();
      if (mounted) setState(() => _busy = null);
    }
  }

  int get _total => _lectures.fold(0, (sum, l) => sum + l.bytes);
  List<FreeableLecture> get _old =>
      _lectures.where((l) => l.daysOld >= 14).toList();
  int get _oldBytes => _old.fold(0, (sum, l) => sum + l.bytes);

  Future<void> _freeOne(FreeableLecture lecture) async {
    final sure = await _ask(
      'Delete the audio of "${lecture.title}"?',
      'Its notes, tasks, quizzes and transcript all stay. You will not be '
          'able to play it back or send it to your AI again.',
      'Delete the audio',
    );
    if (sure != true) return;

    final freed = await _freeing(lecture.id, () => _service.free(lecture.id));
    if (freed == null || !mounted) return;
    Feel.done();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${AudioCleanupService.size(freed)} freed')),
    );
  }

  Future<void> _freeOld() async {
    final sure = await _ask(
      'Free ${AudioCleanupService.size(_oldBytes)}?',
      'The audio of ${_old.length} '
          '${_old.length == 1 ? 'lecture' : 'lectures'} older than two weeks '
          'is deleted. Every one of them keeps its notes, tasks, quizzes and '
          'transcript, and stays in its subject.',
      'Free the space',
    );
    if (sure != true) return;

    final done = await _freeing('all', _service.freeOlderThan);
    if (done == null || !mounted) return;
    Feel.done();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${AudioCleanupService.size(done.bytes)} freed from '
          '${done.lectures} ${done.lectures == 1 ? 'lecture' : 'lectures'}',
        ),
      ),
    );
  }

  Future<bool?> _ask(String title, String body, String confirm) =>
      showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirm),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    appBar: AppBar(title: const Text('Free up space')),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: () {
                      setState(() => _loading = true);
                      _load();
                    },
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          )
        : RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                PageTitle(
                  title: _total == 0
                      ? 'Nothing to free'
                      : AudioCleanupService.size(_total),
                  subtitle: _total == 0
                      ? 'No lecture audio is taking up room'
                      : 'of audio from lectures that already have notes',
                ),
                const SizedBox(height: 18),

                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  decoration: BoxDecoration(
                    color: AppColors.tintMint,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.shield_rounded,
                        size: 18,
                        color: AppColors.inkMint,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Only the audio goes. Your notes, tasks, quizzes, '
                          'transcripts and photos stay exactly where they are, '
                          'and the lecture stays in its subject.',
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.55,
                            color: AppColors.inkMint,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                if (_needed.lectures > 0) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 17,
                          color: AppColors.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${AudioCleanupService.size(_needed.bytes)} is held '
                            'by ${_needed.lectures} '
                            '${_needed.lectures == 1 ? 'lecture that has' : 'lectures that have'} '
                            'no notes yet. That audio is the only copy, so it '
                            'is not offered here — send it to your AI first.',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (_old.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  PrimaryPillButton(
                    label: _busy == 'all'
                        ? 'Freeing…'
                        : 'Free ${AudioCleanupService.size(_oldBytes)} '
                              'from older lectures',
                    icon: Icons.cleaning_services_rounded,
                    onPressed: _busy == null ? _freeOld : null,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Everything older than two weeks. This week and last week '
                    'are left alone, in case the notes came back wrong and you '
                    'want to send a lecture again.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],

                if (_lectures.isNotEmpty) ...[
                  const SizedBox(height: 26),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 10),
                    child: Text(
                      'EVERY LECTURE WITH AUDIO',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                  for (final lecture in _lectures)
                    _Row(
                      lecture: lecture,
                      busy: _busy == lecture.id || _busy == 'all',
                      onFree: () => _freeOne(lecture),
                    ),
                ] else if (_needed.lectures == 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Column(
                      children: [
                        Icon(
                          Icons.check_circle_rounded,
                          size: 36,
                          color: AppColors.inkMint,
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Nothing is taking up room',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Your lectures are all notes and no audio.',
                          style: TextStyle(
                            fontSize: 13,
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

class _Row extends StatelessWidget {
  const _Row({required this.lecture, required this.busy, required this.onFree});

  final FreeableLecture lecture;
  final bool busy;
  final VoidCallback onFree;

  String get _age {
    final days = lecture.daysOld;
    if (days < 1) return 'today';
    if (days == 1) return 'yesterday';
    if (days < 14) return '$days days ago';
    final weeks = days ~/ 7;
    return '$weeks weeks ago';
  }

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 9),
    padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                lecture.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                [
                  AudioCleanupService.size(lecture.bytes),
                  _age,
                  ?lecture.subjectName,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              width: 17,
              height: 17,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else
          IconButton(
            onPressed: onFree,
            tooltip: 'Delete this audio',
            icon: Icon(
              Icons.delete_outline_rounded,
              color: AppColors.textMuted,
            ),
          ),
      ],
    ),
  );
}
