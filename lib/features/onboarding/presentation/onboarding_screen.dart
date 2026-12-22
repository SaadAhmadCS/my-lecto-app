import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_config.dart';
import '../../../core/di/service_locator.dart';
import '../../../core/permissions/permission_service.dart';
import '../../../core/routes/app_router.dart';
import '../../../core/telemetry/data_consent.dart';
import '../../../core/telemetry/telemetry.dart';
import '../../../core/telemetry/telemetry_events.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../class_space/data/class_server.dart';
import '../data/onboarding_state.dart';

/// The first minute with Lecto.
///
/// Five screens, and every one of them has to earn itself. The rule used
/// throughout: ask for nothing until the reason for it has been said in a
/// sentence the person would actually agree with. A microphone prompt with no
/// explanation in front of it is how an app gets denied on first launch and
/// then quietly never works again.
///
/// Every step can be skipped. Nothing here is a wall.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _controller = PageController();
  int _page = 0;

  /// Null until asked; then whether it was allowed.
  bool? _mic;
  bool? _notifications;

  /// A build with no server to talk to has no class to join.
  static final _hasClasses = ClassServer.isConfigured;

  static final _pages = _hasClasses ? 6 : 5;

  /// Back from the phone's settings, where a refused permission has to be
  /// allowed: look again, so the step says what is true now.
  late final AppLifecycleListener _back;

  @override
  void initState() {
    super.initState();
    _back = AppLifecycleListener(onResume: _recheck);
  }

  @override
  void dispose() {
    _back.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _recheck() async {
    final permissions = sl<PermissionService>();
    final mic = _mic == false ? await permissions.hasMicrophone() : _mic;
    final notifications = _notifications == false
        ? await permissions.hasNotifications()
        : _notifications;
    if (!mounted) return;
    setState(() {
      _mic = mic;
      _notifications = notifications;
    });
  }

  /// Once Android stops asking, the only way to allow it is in Settings. The
  /// button used to do nothing at all.
  Future<void> _openSettings() async {
    Feel.select();
    await sl<PermissionService>().openSettings();
  }

  void _go(int page) {
    Feel.select();
    if (page >= _pages) {
      _finish();
      return;
    }
    _controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 380),
      curve: Motion.shape,
    );
  }

  Future<void> _finish({bool skipped = false}) async {
    await OnboardingState.markDone();
    await Telemetry.i.record(
      skipped ? Ev.onboardingSkipped : Ev.onboardingFinished,
      {'at_step': _page},
    );
    if (!mounted) return;
    context.go(AppRoutes.home);
  }

  Future<void> _askMicrophone() async {
    Feel.select();
    await Telemetry.i.record(Ev.permissionAsked, {'kind': 'microphone'});
    final granted = await sl<PermissionService>().requestMicrophone();
    await Telemetry.i.record(Ev.permissionResult, {
      'kind': 'microphone',
      'granted': granted,
    });
    if (!mounted) return;
    setState(() => _mic = granted);
  }

  Future<void> _askNotifications() async {
    Feel.select();
    await Telemetry.i.record(Ev.permissionAsked, {'kind': 'notifications'});
    final granted = await sl<PermissionService>().requestNotifications();
    await Telemetry.i.record(Ev.permissionResult, {
      'kind': 'notifications',
      'granted': granted,
    });
    if (!mounted) return;
    setState(() => _notifications = granted);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            _TopBar(
              page: _page,
              pages: _pages,
              onSkip: () => _finish(skipped: true),
            ),
            Expanded(
              child: PageView(
                controller: _controller,
                onPageChanged: (page) {
                  setState(() => _page = page);
                  Telemetry.i.record(Ev.onboardingStep, {'step': page});
                },
                children: [
                  _Welcome(onNext: () => _go(1)),
                  _Microphone(
                    granted: _mic,
                    onAsk: _mic == false ? _openSettings : _askMicrophone,
                    onNext: () => _go(2),
                  ),
                  _Notifications(
                    granted: _notifications,
                    onAsk: _notifications == false
                        ? _openSettings
                        : _askNotifications,
                    onNext: () => _go(3),
                  ),
                  if (_hasClasses)
                    _YourClass(
                      onJoin: () async {
                        Feel.select();
                        await context.push(AppRoutes.classJoin);
                        if (mounted) _go(4);
                      },
                      onNext: () => _go(4),
                    ),
                  _YourWeek(
                    onImport: () async {
                      Feel.select();
                      await context.push(AppRoutes.timetableImport);
                      if (mounted) _go(_pages - 1);
                    },
                    onNext: () => _go(_pages - 1),
                  ),
                  _Consent(onDone: _finish),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.page,
    required this.pages,
    required this.onSkip,
  });

  final int page;
  final int pages;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 12, 4),
    child: Row(
      children: [
        for (int i = 0; i < pages; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Motion.shape,
            margin: const EdgeInsets.only(right: 6),
            height: 4,
            width: i == page ? 26 : 12,
            decoration: BoxDecoration(
              color: i <= page ? AppColors.primary : AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        const Spacer(),
        // The last page is the consent question, and "Skip" there would be an
        // ambiguous answer to it. It has its own two clear buttons instead.
        if (page < pages - 1)
          TextButton(
            onPressed: onSkip,
            child: Text(
              'Skip',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    ),
  );
}

/// The shared shape of a step: art, a headline, a paragraph, buttons.
class _Step extends StatelessWidget {
  const _Step({
    required this.icon,
    required this.tint,
    required this.title,
    required this.body,
    required this.children,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String body;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(icon, size: 30, color: tint),
          ),
          const SizedBox(height: 22),
          Text(
            title,
            style: const TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w900,
              height: 1.14,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            body,
            style: TextStyle(
              fontSize: 14.5,
              height: 1.6,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 26),
          ...children,
        ],
      ),
    );
  }
}

class _Primary extends StatelessWidget {
  const _Primary({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
      ),
    ),
  );
}

class _Quiet extends StatelessWidget {
  const _Quiet({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 14),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w700,
          color: AppColors.textSecondary,
        ),
      ),
    ),
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onNext});

  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => _Step(
    icon: Icons.mic_rounded,
    tint: AppColors.primary,
    title: 'Record the class.\nGet the notes.',
    body:
        'Lecto records your lecture and keeps it on this phone. When you are '
        'ready, you hand the recording to whichever AI app you already use — '
        'Gemini, Claude, Grok — and paste the reply back. Lecto turns it into '
        'notes, deadlines, quizzes and a study guide.\n\n'
        'There is no account and nothing to pay for.',
    children: [_Primary(label: 'Show me', onTap: onNext)],
  );
}

class _Microphone extends StatelessWidget {
  const _Microphone({
    required this.granted,
    required this.onAsk,
    required this.onNext,
  });

  /// Null until asked.
  final bool? granted;
  final VoidCallback onAsk;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => _Step(
    icon: Icons.graphic_eq_rounded,
    tint: AppColors.inkSky,
    title: 'The microphone',
    body:
        'Lecto needs it to record a lecture. It only ever records when you '
        'press record or tap a class reminder — never in the background, and '
        'never without the recording being visible in your notification '
        'shade the whole time.',
    children: [
      if (granted == true)
        const _Outcome(ok: true, text: 'Ready to record')
      else if (granted == false) ...[
        const _Outcome(
          ok: false,
          text:
              'Lecto cannot record without it. Allow it in Settings, under '
              'Permissions, then Microphone.',
        ),
        const SizedBox(height: 14),
        _Primary(label: 'Open settings', onTap: onAsk),
      ] else
        _Primary(label: 'Allow the microphone', onTap: onAsk),
      const SizedBox(height: 10),
      _Quiet(label: granted == true ? 'Next' : 'Not now', onTap: onNext),
    ],
  );
}

class _Notifications extends StatelessWidget {
  const _Notifications({
    required this.granted,
    required this.onAsk,
    required this.onNext,
  });

  /// Null until asked.
  final bool? granted;
  final VoidCallback onAsk;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => _Step(
    icon: Icons.notifications_active_rounded,
    tint: AppColors.inkLavender,
    title: 'A nudge before class',
    body:
        'Two minutes before each class in your timetable, Lecto reminds you — '
        'tap it and recording starts already filed under the right subject.\n\n'
        'It also nudges you in the evening to go over the day before it piles '
        'up, which is the part that actually saves you in exam week.',
    children: [
      // It said "Done" whether reminders were allowed or refused, so somebody
      // who refused found out the morning a class went unrecorded.
      if (granted == true)
        const _Outcome(ok: true, text: 'Reminders are on')
      else if (granted == false) ...[
        const _Outcome(
          ok: false,
          text:
              'Reminders are off, so Lecto cannot remind you before class. '
              'Turn notifications on in Settings to get them.',
        ),
        const SizedBox(height: 14),
        _Primary(label: 'Open settings', onTap: onAsk),
      ] else
        _Primary(label: 'Turn reminders on', onTap: onAsk),
      const SizedBox(height: 10),
      _Quiet(label: granted == null ? 'Not now' : 'Next', onTap: onNext),
    ],
  );
}

/// What came of asking: a tick, or what is missing and why it matters.
class _Outcome extends StatelessWidget {
  const _Outcome({required this.ok, required this.text});

  final bool ok;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
        color: ok ? AppColors.inkMint : AppColors.warning,
        size: 20,
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text,
          style: TextStyle(
            fontWeight: ok ? FontWeight.w800 : FontWeight.w600,
            height: 1.4,
          ),
        ),
      ),
    ],
  );
}

/// Joining the class, offered where a new student will see it.
///
/// It lived only in Settings, so each of a class of fifty had to be told
/// where to find it. Joining fills in the subjects and the timetable, which
/// is why it comes before the timetable step.
class _YourClass extends StatelessWidget {
  const _YourClass({required this.onJoin, required this.onNext});

  final VoidCallback onJoin;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => _Step(
    icon: Icons.groups_rounded,
    tint: AppColors.primary,
    title: 'Your class',
    body:
        'If your class representative gave you a class code, join now. Your '
        'subjects and timetable fill themselves in, and you see what the CR '
        'posts: quizzes, deadlines, room changes.\n\n'
        'No code yet? You can join later from Settings.',
    children: [
      _Primary(label: 'I have a class code', onTap: onJoin),
      const SizedBox(height: 10),
      _Quiet(label: 'Not now', onTap: onNext),
    ],
  );
}

class _YourWeek extends StatelessWidget {
  const _YourWeek({required this.onImport, required this.onNext});

  final VoidCallback onImport;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => _Step(
    icon: Icons.calendar_month_rounded,
    tint: AppColors.inkMint,
    title: 'Your week',
    body:
        'Add your timetable and Lecto knows which class is starting, files '
        'every recording under the right subject, and works out which days '
        'are teaching days and which are free.\n\n'
        'You can always do this later from Settings.',
    children: [
      _Primary(label: 'Add my timetable', onTap: onImport),
      const SizedBox(height: 10),
      _Quiet(label: 'I will do it later', onTap: onNext),
    ],
  );
}

/// The consent question.
///
/// Both answers are buttons of the same weight. No pre-ticked box, no "we
/// value your privacy" banner with one obvious escape, and nothing dimmed to
/// steer the answer — because the whole point of the rest of the app's
/// promise is that this question gets a real answer.
class _Consent extends StatefulWidget {
  const _Consent({required this.onDone});

  final Future<void> Function() onDone;

  @override
  State<_Consent> createState() => _ConsentState();
}

class _ConsentState extends State<_Consent> {
  bool _courseNames = false;

  Future<void> _answer(bool yes) async {
    Feel.select();
    await Telemetry.i.setConsent(
      DataConsent(usage: yes, courseDetails: yes && _courseNames, asked: true),
    );
    await widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    // A build with nowhere to send does not ask a question it cannot act on.
    if (!AppConfig.canSend) {
      return _Step(
        icon: Icons.lock_rounded,
        tint: AppColors.inkMint,
        title: 'That is everything',
        body:
            'Your lectures, notes and timetable stay on this phone. This '
            'build has no internet permission at all.',
        children: [
          _Primary(label: 'Start using Lecto', onTap: () => widget.onDone()),
        ],
      );
    }

    return _Step(
      icon: Icons.favorite_rounded,
      tint: AppColors.primary,
      title: 'One last thing',
      body:
          'Lecto is made by one student, for his own class. May it send '
          'anonymous counts — how long a recording took, which step failed, '
          'which screen showed an error — so the broken parts can be found '
          'and fixed?\n\n'
          'Your recordings, notes and tasks are never part of it. Not with '
          'this on, not ever. You can change your mind in Settings, and see '
          'every line that has been sent.',
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Include my course names, so patterns like "the 8am lab '
                  'gets missed" can be spotted',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              Switch(
                value: _courseNames,
                onChanged: (on) {
                  Feel.select();
                  setState(() => _courseNames = on);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _Primary(label: 'Yes, help improve Lecto', onTap: () => _answer(true)),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: () => _answer(false),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 15),
              side: const BorderSide(color: AppColors.border),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: const Text(
              'No, keep everything on my phone',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Center(
          child: Text(
            'Either way, every feature works the same.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        ),
      ],
    );
  }
}
