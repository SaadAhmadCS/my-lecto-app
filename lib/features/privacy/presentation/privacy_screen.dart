import 'package:flutter/material.dart';

import '../../../core/config/app_config.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../core/telemetry/data_consent.dart';
import '../../../core/telemetry/telemetry.dart';
import '../../../shared/widgets/page_title.dart';
import 'sent_data_screen.dart';

/// What leaves the phone, decided by the person it belongs to.
///
/// The whole screen is built on one idea: anything claimed here can be
/// checked. The toggles say exactly what they turn on, "See what has been
/// sent" shows the actual queue rather than a description of it, and deleting
/// really deletes rather than setting a flag.
class PrivacyScreen extends StatefulWidget {
  const PrivacyScreen({super.key});

  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  DataConsent _consent = const DataConsent();
  bool _loading = true;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final consent = await DataConsentStore.read();
    if (!mounted) return;
    setState(() {
      _consent = consent;
      _loading = false;
    });
  }

  Future<void> _set(DataConsent next) async {
    setState(() => _consent = next);
    await Telemetry.i.setConsent(next.copyWith(asked: true));
  }

  Future<void> _deleteEverything() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete everything you have sent?'),
        content: const Text(
          'Every count and timing this phone has sent is deleted, here and on '
          'the server. Sharing is turned off.\n\n'
          'Your lectures, notes and timetable are not touched — they were '
          'never sent anywhere.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Delete it all'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;

    setState(() => _deleting = true);
    final serverCleared = await Telemetry.i.forgetEverything();
    if (!mounted) return;
    setState(() {
      _deleting = false;
      _consent = const DataConsent();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        // The phone is always wiped. The server needs a connection, and
        // saying "deleted" when it could not be reached would be the exact
        // kind of comfortable lie this screen exists to avoid.
        content: Text(
          serverCleared
              ? 'Deleted. Nothing is being collected.'
              : 'Deleted from this phone, and collection is off. The server '
                    'could not be reached — try again on a connection.',
        ),
        duration: Duration(seconds: serverCleared ? 3 : 6),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Privacy & data')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                const PageTitle(
                  title: 'What leaves this phone',
                  subtitle: 'Short answer: your lectures never do',
                ),
                const SizedBox(height: 18),

                const _NeverCard(),
                const SizedBox(height: 20),

                if (!AppConfig.canSend) ...[
                  const _BuildCannotSendCard(),
                  const SizedBox(height: 20),
                ],

                _Card(
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _consent.usage,
                    onChanged: (on) => _set(_consent.copyWith(usage: on)),
                    title: const Text(
                      'Help fix what is broken',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      'Counts and timings: how long a recording took, which '
                      'step failed, which screen errored. No words from your '
                      'lectures, ever.',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),

                if (_consent.usage) ...[
                  const SizedBox(height: 14),
                  _Card(
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _consent.courseDetails,
                      onChanged: (on) =>
                          _set(_consent.copyWith(courseDetails: on)),
                      title: const Text(
                        'Include my course names',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        'Lets Lecto work out things like "the 8am lab is the '
                        'one that gets missed". Course names only — never a '
                        'word of what was taught in them.',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 20),
                _Card(
                  child: Column(
                    children: [
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        onTap: () {
                          Feel.select();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const SentDataScreen(),
                              settings: const RouteSettings(
                                name: '/privacy/sent',
                              ),
                            ),
                          );
                        },
                        title: const Text(
                          'See what has been sent',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          'Every line, in full. Not a summary.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        onTap: _deleting ? null : _deleteEverything,
                        title: Text(
                          'Delete everything',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: _deleting
                                ? AppColors.textMuted
                                : AppColors.error,
                          ),
                        ),
                        subtitle: Text(
                          'Here and on the server. Your lectures stay.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        trailing: _deleting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : null,
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 22),
                Text(
                  'Lecto is made by one student for his class. Nothing here is '
                  'sold, shared with anyone, or used to advertise to you. It '
                  'exists so the app can be fixed before you have to complain '
                  'about it.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.55,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
    );
  }
}

/// The list that does not change, whatever any toggle says.
///
/// Joining a class is the one thing that shares anything about you — your
/// name, to your classmates — so it is named here rather than left for
/// somebody to discover. A list like this is worth nothing the moment one
/// line of it turns out to be untrue.
class _NeverCard extends StatelessWidget {
  const _NeverCard();

  static const _never = [
    'Your recordings — the audio never leaves this phone',
    'Your transcripts and notes',
    'Your tasks, deadlines and quizzes',
    'Anything from your class WhatsApp groups',
    'Your email, phone number, contacts or location',
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.inkMint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.inkMint.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'NEVER SENT — NOT EVEN WITH EVERYTHING ON',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
              color: AppColors.inkMint,
            ),
          ),
          const SizedBox(height: 12),
          for (final line in _never)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.block_rounded, size: 15, color: AppColors.inkMint),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      line,
                      style: const TextStyle(fontSize: 13, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Text(
            'If you join your class, your classmates see your name next to '
            'what you post. Nothing else about you, and none of your '
            'lectures.',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.45,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown on a build that has nowhere to send to, which is every build you
/// compile yourself. Saying so is more useful than hiding the screen.
class _BuildCannotSendCard extends StatelessWidget {
  const _BuildCannotSendCard();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.wifi_off_rounded, size: 18, color: AppColors.textMuted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'This build has no network permission and nowhere to send to. '
            'The switches below will not do anything.',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: AppColors.textSecondary,
            ),
          ),
        ),
      ],
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: AppColors.border),
    ),
    child: child,
  );
}
