import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/user_profile.dart';
import '../../../core/routes/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../../../shared/widgets/primary_pill_button.dart';
import '../data/class_models.dart';
import '../data/class_server.dart';
import 'class_field.dart';
import 'create_class_screen.dart';

/// Asking to be verified as the CR of your section.
///
/// The one door in the app that leads anywhere other than your own lectures.
/// Behind it is the power to set forty people's timetables and announce their
/// deadlines, which is why a person checks it and not a piece of code: "I am
/// the CR" is a claim about the world, and no amount of validation can test
/// it. So the form collects enough for somebody to go and ask, and says
/// plainly that is what will happen.
class BecomeCrScreen extends StatefulWidget {
  const BecomeCrScreen({super.key});

  @override
  State<BecomeCrScreen> createState() => _BecomeCrScreenState();
}

class _BecomeCrScreenState extends State<BecomeCrScreen> {
  final _name = TextEditingController();
  final _roll = TextEditingController();
  final _university = TextEditingController();
  final _department = TextEditingController();
  final _section = TextEditingController();
  final _contact = TextEditingController();
  final _vouch = TextEditingController();

  CrStatus _status = CrStatus.unknown;

  /// Nobody could say whether this phone has asked already.
  bool _unreachable = false;
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _roll,
      _university,
      _department,
      _section,
      _contact,
      _vouch,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final name = await UserProfile.name();
    final status = await ClassServer.crStatus();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _sending = false;
      if (_name.text.isEmpty) _name.text = name;
      // What was known before is still the best guess there is.
      _unreachable = status == null && _status.state == CrState.none;
      if (status == null) return;
      _status = status;
      if (status.section != null && _section.text.isEmpty) {
        _section.text = status.section!;
      }
    });
  }

  Future<void> _retry() async {
    setState(() => _loading = true);
    await _load();
  }

  bool get _ready =>
      _name.text.trim().length > 2 &&
      _roll.text.trim().isNotEmpty &&
      _section.text.trim().isNotEmpty &&
      _contact.text.trim().isNotEmpty;

  Future<void> _send() async {
    if (_sending || !_ready) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ClassServer.requestCr(
        fullName: _name.text,
        rollNo: _roll.text,
        university: _university.text,
        department: _department.text,
        sectionName: _section.text,
        contact: _contact.text,
        vouchedBy: _vouch.text,
      );
      Feel.done();
      if (!mounted) return;
      // It went, whatever the next question to the server comes back with.
      setState(
        () => _status = CrStatus(
          state: CrState.waiting,
          section: _section.text.trim(),
        ),
      );
      await _load();
    } on ClassError catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    body: SafeArea(
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _unreachable
          ? _Unreachable(onRetry: _retry)
          : switch (_status.state) {
              CrState.waiting => _Waiting(status: _status, onCheck: _load),
              CrState.verified => _Verified(
                status: _status,
                onMade: () async {
                  await _load();
                  // By name, not by going back: this screen was opened to get
                  // a class, and now there is one.
                  if (context.mounted) {
                    context.pushReplacement(AppRoutes.classManage);
                  }
                },
              ),
              CrState.refused || CrState.none => _buildForm(),
            },
    ),
  );

  Widget _buildForm() {
    final refused = _status.state == CrState.refused;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      children: [
        PageTitle(
          title: refused ? 'Ask again' : 'Set up your class',
          subtitle: refused
              ? 'Your last request was not approved'
              : 'For class representatives only',
          showBack: true,
        ),
        const SizedBox(height: 14),

        if (refused && _status.note != null) ...[
          _Note(
            tint: AppColors.inkCoral,
            icon: Icons.info_outline_rounded,
            title: 'What we said last time',
            body: _status.note!,
          ),
          const SizedBox(height: 16),
        ],

        _Note(
          tint: AppColors.primary,
          icon: Icons.verified_user_outlined,
          title: 'Why we ask all this',
          body:
              'A CR sets the timetable and announces deadlines for the whole '
              'section, so somebody checks by hand that you really are one. '
              'We may message you to confirm. Nothing here is shown to your '
              'classmates — they only ever see your name.',
        ),
        const SizedBox(height: 22),

        ClassField(
          controller: _name,
          label: 'Your full name',
          hint: 'As it is on the class list',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        ClassField(
          controller: _roll,
          label: 'Roll number',
          hint: 'e.g. BCS-21-F-001',
          capitals: TextCapitalization.characters,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        ClassField(
          controller: _section,
          label: 'Which section',
          hint: 'e.g. BCS-6A',
          capitals: TextCapitalization.characters,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        ClassField(
          controller: _university,
          label: 'University',
          hint: 'e.g. Riphah International University',
          optional: true,
        ),
        const SizedBox(height: 16),
        ClassField(
          controller: _department,
          label: 'Department',
          hint: 'e.g. Computing',
          optional: true,
        ),
        const SizedBox(height: 16),
        ClassField(
          controller: _contact,
          label: 'Where to reach you',
          hint: 'A phone number or email',
          keyboard: TextInputType.emailAddress,
          capitals: TextCapitalization.none,
          help: 'Used once, to confirm you are the CR. Never shown to anyone.',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        ClassField(
          controller: _vouch,
          label: 'Who can vouch for you',
          hint: 'A teacher, the last CR, anyone we could ask',
          lines: 3,
          optional: true,
          help: 'The quickest way to get approved.',
        ),

        if (_error != null) ...[
          const SizedBox(height: 18),
          _Note(
            tint: AppColors.error,
            icon: Icons.error_outline_rounded,
            title: 'Not sent',
            body: _error!,
          ),
        ],

        const SizedBox(height: 26),
        PrimaryPillButton(
          label: _sending ? 'Sending…' : 'Send for approval',
          icon: Icons.send_rounded,
          onPressed: _ready && !_sending ? _send : null,
        ),
        const SizedBox(height: 14),
        Text(
          'Not a CR? You do not need any of this — ask your CR for the class '
          'code and join instead.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            height: 1.5,
            color: AppColors.textMuted,
          ),
        ),
      ],
    );
  }
}

/// No answer, so no form.
///
/// An empty form here would tell somebody who applied yesterday that their
/// request was lost, and they would fill it in again.
class _Unreachable extends StatelessWidget {
  const _Unreachable({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(28, 16, 28, 40),
    children: [
      const _Back(),
      const SizedBox(height: 34),
      const Icon(Icons.wifi_off_rounded, size: 48, color: AppColors.textMuted),
      const SizedBox(height: 22),
      const Text(
        'No answer from the class',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 12),
      const Text(
        'Setting up a class needs the internet. Check your connection and '
        'try again.',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 14,
          height: 1.6,
          color: AppColors.textSecondary,
        ),
      ),
      const SizedBox(height: 28),
      PrimaryPillButton(
        label: 'Try again',
        icon: Icons.refresh_rounded,
        onPressed: onRetry,
      ),
    ],
  );
}

/// Sent, and nobody has looked yet.
class _Waiting extends StatelessWidget {
  const _Waiting({required this.status, required this.onCheck});

  final CrStatus status;
  final Future<void> Function() onCheck;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(28, 16, 28, 40),
    children: [
      const _Back(),
      const SizedBox(height: 34),
      Icon(Icons.hourglass_top_rounded, size: 48, color: AppColors.primary),
      const SizedBox(height: 22),
      const Text(
        'Sent for approval',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 12),
      Text(
        status.section == null
            ? 'Somebody will check and get back to you. You may get a message '
                  'asking you to confirm.'
            : 'We are checking that you are the CR of ${status.section}. You '
                  'may get a message asking you to confirm.',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 14,
          height: 1.6,
          color: AppColors.textSecondary,
        ),
      ),
      const SizedBox(height: 28),
      OutlinedButton(
        onPressed: onCheck,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 15),
          side: const BorderSide(color: AppColors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),
        child: const Text(
          'Check again',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
      ),
      const SizedBox(height: 20),
      Text(
        'Everything else in Lecto works as normal while you wait.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, height: 1.5, color: AppColors.textMuted),
      ),
    ],
  );
}

/// Approved, and the class has not been made yet.
class _Verified extends StatelessWidget {
  const _Verified({required this.status, required this.onMade});

  final CrStatus status;
  final Future<void> Function() onMade;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(28, 16, 28, 40),
    children: [
      const _Back(),
      const SizedBox(height: 34),
      Icon(Icons.verified_rounded, size: 48, color: AppColors.inkMint),
      const SizedBox(height: 22),
      const Text(
        'You are verified',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 12),
      Text(
        status.hasClass
            ? 'Your class is already set up. Open it from Settings to add '
                  'subjects or see who is waiting to join.'
            : 'Next: name your class, put its subjects in with when they '
                  'meet, and hand the code to your section.',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 14,
          height: 1.6,
          color: AppColors.textSecondary,
        ),
      ),
      const SizedBox(height: 28),
      if (status.hasClass)
        // Was a dead end: a screen telling somebody to go to Settings, with
        // nothing on it to tap and no app bar to go back from.
        PrimaryPillButton(
          label: 'Open your class',
          icon: Icons.arrow_forward_rounded,
          onPressed: () {
            Feel.select();
            context.pushReplacement(AppRoutes.classManage);
          },
        )
      else
        PrimaryPillButton(
          label: 'Create the class',
          icon: Icons.add_rounded,
          onPressed: () async {
            Feel.select();
            final made = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => CreateClassScreen(section: status.section),
                settings: const RouteSettings(name: '/class/create'),
              ),
            );
            if (made == true) await onMade();
          },
        ),
    ],
  );
}

/// The way back, for the states of this screen that have no form above them.
///
/// A full-screen route with no app bar and nothing to tap is a dead end on a
/// phone with gesture navigation, where the back swipe is not obvious and not
/// always on.
class _Back extends StatelessWidget {
  const _Back();

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Material(
      color: AppColors.surface,
      shape: const CircleBorder(side: BorderSide(color: AppColors.border)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => Navigator.of(context).maybePop(),
        child: const Padding(
          padding: EdgeInsets.all(9),
          child: Icon(Icons.arrow_back_rounded, size: 20),
        ),
      ),
    ),
  );
}

/// A short box that explains something, in one of the app's tints.
class _Note extends StatelessWidget {
  const _Note({
    required this.tint,
    required this.icon,
    required this.title,
    required this.body,
  });

  final Color tint;
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
    decoration: BoxDecoration(
      color: tint.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: tint.withValues(alpha: 0.22)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 17, color: tint),
            const SizedBox(width: 8),
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                color: tint,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(body, style: const TextStyle(fontSize: 13, height: 1.55)),
      ],
    ),
  );
}
