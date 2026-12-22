import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/errors/error_messages.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/handoff_bundle.dart';
import '../data/handoff_service.dart';

/// Reading your own notes on the laptop in front of you.
///
/// The whole screen is one number and one sentence about what it does. The
/// explaining happens before the button, not after it, because what this does
/// — send your notes somewhere, briefly — is the sort of thing somebody
/// should agree to knowing, not discover.
class StudyOnLaptopScreen extends StatefulWidget {
  const StudyOnLaptopScreen({super.key});

  @override
  State<StudyOnLaptopScreen> createState() => _StudyOnLaptopScreenState();
}

class _StudyOnLaptopScreenState extends State<StudyOnLaptopScreen> {
  static const _service = HandoffService();

  Handoff? _handoff;
  bool _sending = false;
  String? _failed;
  Timer? _tick;

  ({int lectures, int subjects, int slots, int bytes})? _about;
  bool _uncounted = false;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _measure() async {
    try {
      final bundle = await HandoffBundle.build();
      if (!mounted) return;
      setState(() => _about = HandoffBundle.describe(bundle));
    } catch (e) {
      // Only the count above the button. Sending builds it again, and says
      // what went wrong if it is still wrong then.
      debugPrint('Handoff: could not count the notes ($e)');
      if (mounted) setState(() => _uncounted = true);
    }
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _failed = null;
    });
    try {
      final handoff = await _service.send();
      if (!mounted) return;
      Feel.done();
      setState(() {
        _handoff = handoff;
        _sending = false;
      });
      // The code is only good for half an hour, and a countdown is the
      // honest way to say so.
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {});
        if (_handoff?.expired ?? true) _tick?.cancel();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _failed = ErrorMessages.from(e, action: 'send your notes');
      });
    }
  }

  Future<void> _stop() async {
    final handoff = _handoff;
    if (handoff == null) return;
    _tick?.cancel();
    setState(() => _handoff = null);
    await _service.cancel(handoff.code);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Taken back. That code is dead.')),
    );
  }

  String get _left {
    final left = _handoff?.left ?? Duration.zero;
    final m = left.inMinutes;
    final s = left.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    appBar: AppBar(title: const Text('Study on a laptop')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      children: [if (_handoff == null) ..._before() else ..._after()],
    ),
  );

  // ------------------------------------------------------------ before

  List<Widget> _before() => [
    PageTitle(
      title: 'Your notes, on a laptop',
      subtitle: _about == null
          ? (_uncounted
                ? 'Your notes, subjects and timetable'
                : 'Counting what you have…')
          : '${_about!.lectures} '
                '${_about!.lectures == 1 ? 'lecture' : 'lectures'} with notes, '
                '${_about!.subjects} '
                '${_about!.subjects == 1 ? 'subject' : 'subjects'} and your '
                'timetable',
    ),
    const SizedBox(height: 18),

    _Step(
      n: 1,
      text:
          'Tap the button. Your phone locks your notes with an eight '
          'character code and sends the locked copy.',
    ),
    _Step(
      n: 2,
      text:
          'On the laptop, open my-lecto.pages.dev/study and type the '
          'code your phone shows you.',
    ),
    _Step(
      n: 3,
      text:
          'Your notes open there. After half an hour the code dies and the '
          'copy deletes itself.',
    ),

    const SizedBox(height: 20),
    Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: AppColors.tintMint,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_rounded, size: 18, color: AppColors.inkMint),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'The code never leaves these two devices, and it is the only '
              'thing that can open the copy. Nobody running Lecto can read '
              'your notes, and neither can anybody who gets at the database.',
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

    const SizedBox(height: 12),
    Container(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        'Your notes go, and your subjects and timetable. Your recordings do '
        'not — the audio stays on this phone, and so do your transcripts and '
        'your photos.'
        '${_about == null ? '' : ' About ${HandoffBundle.size(_about!.bytes)} is sent.'}',
        style: TextStyle(
          fontSize: 12.5,
          height: 1.5,
          color: AppColors.textSecondary,
        ),
      ),
    ),

    const SizedBox(height: 24),
    PrimaryPillButton(
      label: _sending ? 'Locking and sending…' : 'Send to my laptop',
      icon: Icons.laptop_mac_rounded,
      onPressed: _sending || (_about?.lectures ?? 0) == 0 ? null : _send,
    ),
    if ((_about?.lectures ?? 0) == 0) ...[
      const SizedBox(height: 10),
      Text(
        'You have no lectures with notes yet, so there would be nothing to '
        'read on the laptop.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
      ),
    ],
    if (_failed != null) ...[
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
        decoration: BoxDecoration(
          color: AppColors.errorBg,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          'It could not be sent. $_failed',
          style: TextStyle(fontSize: 13, height: 1.5, color: AppColors.error),
        ),
      ),
    ],
  ];

  // ------------------------------------------------------------- after

  List<Widget> _after() {
    final handoff = _handoff!;
    final dead = handoff.expired;
    return [
      PageTitle(
        title: dead ? 'That code has expired' : 'Type this on your laptop',
        subtitle: dead
            ? 'The copy has deleted itself. Send again to get a new code.'
            : 'my-lecto.pages.dev/study',
      ),
      const SizedBox(height: 20),

      GestureDetector(
        onTap: dead
            ? null
            : () {
                Clipboard.setData(ClipboardData(text: handoff.code));
                Feel.select();
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('Code copied')));
              },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 30),
          decoration: BoxDecoration(
            color: dead ? AppColors.surfaceMuted : AppColors.tintCoral,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            children: [
              Text(
                handoff.spaced,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 38,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 7,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: dead ? AppColors.textMuted : AppColors.inkCoral,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                dead ? 'expired' : 'gone in $_left · tap to copy',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: dead ? AppColors.textMuted : AppColors.inkCoral,
                ),
              ),
            ],
          ),
        ),
      ),

      const SizedBox(height: 22),
      if (!dead)
        Text(
          '${handoff.lectures} '
          '${handoff.lectures == 1 ? 'lecture is' : 'lectures are'} waiting '
          'for you, ${HandoffBundle.size(handoff.bytes)} in all. Keep this '
          'screen open if you like — it makes no difference, the copy is '
          'already sent.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.6,
            color: AppColors.textSecondary,
          ),
        ),

      const SizedBox(height: 26),
      if (dead)
        PrimaryPillButton(
          label: 'Send again',
          icon: Icons.refresh_rounded,
          onPressed: _send,
        )
      else
        Center(
          child: TextButton.icon(
            onPressed: _stop,
            icon: const Icon(Icons.lock_clock_rounded, size: 18),
            label: const Text('Take it back now'),
          ),
        ),
    ];
  }
}

/// One of the three things that happen, numbered, because this is a thing
/// somebody does across two devices and the order matters.
class _Step extends StatelessWidget {
  const _Step({required this.n, required this.text});

  final int n;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.tintCoral,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            '$n',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: AppColors.inkCoral,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.55,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
