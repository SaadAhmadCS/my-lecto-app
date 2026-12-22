import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../core/constants/app_constants.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/user_profile.dart';
import '../../../../shared/widgets/page_title.dart';
import '../../../../core/routes/app_router.dart';
import '../../../study_time/data/study_backlog.dart';
import '../../../study_time/data/study_plan.dart';
import '../../../study_time/services/study_reminder_service.dart';
import '../../../../core/di/service_locator.dart';
import '../../../timetable/data/timetable_dao.dart';
import '../../../timetable/services/class_reminder_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/errors/error_messages.dart';
import '../../../../core/services/audio_merge_service.dart';
import '../../../recording/data/services/audio_cleanup_service.dart';
import '../../../../core/services/feedback_service.dart';
import '../../../recording/data/local/recording_feed.dart';
import '../../../../core/constants/transcription_language.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/motion.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/errors/app_error_handler.dart';
import '../../../../core/telemetry/crash_reporting.dart';
import '../../../../core/telemetry/data_consent.dart';
import '../../../../core/update/update_checker.dart';
import '../../../class_space/data/class_models.dart';
import '../../../class_space/data/class_offers.dart';
import '../../../class_space/data/class_server.dart';
import '../../../class_space/data/enrolment_store.dart';
import '../../../../core/update/update_prompt.dart';
import '../../../../core/config/app_version.dart';

/// What a settings row showed last time, held for the life of the app.
///
/// Every row here loads its own fact — your name, the cache size, the backlog,
/// whether you are a verified CR — and each one used to draw a placeholder
/// first and the truth a moment later. Opening the tab replayed that flash of
/// wrong values on every single visit, which does not read as loading. It
/// reads as the page glitching, and it makes somebody doubt what they just
/// saw.
///
/// Remembering the last value means the second visit onwards opens on the
/// truth, and the only thing that ever changes on screen is information that
/// has genuinely changed.
class _Last<T> {
  T? _value;

  T or(T fallback) => _value ?? fallback;

  T remember(T fresh) => _value = fresh;
}

/// Settings screen — you, your week, and how the app behaves.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: ListView(
          // Bottom room for the floating nav dock.
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 130),
          children: [
            const PageTitle(title: 'You', subtitle: 'Settings and your week'),
            const SizedBox(height: 18),
            const _ProfileCard(),
            const SizedBox(height: 12),
            const _TimetableCard(),
            const SizedBox(height: 24),

            // Read-only facts rather than taps that do nothing. Both are
            // compile-time settings; tapping them used to say "Coming soon".
            _buildSection(
              title: 'Recording',
              children: [
                _SettingsTile(
                  icon: Icons.timer_rounded,
                  color: AppColors.primary,
                  title: 'Saved as it records',
                  subtitle:
                      'If the phone dies, only the last second is lost. '
                      'Long lectures are kept in '
                      '${AppConstants.defaultChunkDurationMinutes}-minute parts',
                ),
                _SettingsTile(
                  icon: Icons.graphic_eq_rounded,
                  color: AppColors.inkSky,
                  title: 'Audio quality',
                  subtitle:
                      'Voice · AAC '
                      '${AppConstants.audioBitRate ~/ 1000}kbps mono, about '
                      '${(AppConstants.audioBitRate / 8 * 3600 / 1000000).round()}MB an hour',
                ),
              ],
            ),
            _buildSection(
              title: 'Notes',
              children: const [_TranscriptionLanguageTile()],
            ),
            // The whole class system, behind two rows. Somebody who never
            // taps either of them has an app about their own lectures and
            // nothing else, which is how most people will use Lecto.
            _buildSection(
              title: 'Your class',
              children: const [_JoinClassTile(), _BecomeCrTile()],
            ),
            _buildSection(
              title: 'Study time',
              children: const [_StudyTimeTile(), _LaptopTile()],
            ),
            _buildSection(
              title: 'Privacy & data',
              children: const [_PrivacyTile()],
            ),
            _buildSection(
              title: 'Storage',
              children: const [_FreeSpaceTile(), _ClearCacheTile()],
            ),

            if (kDebugMode)
              _buildSection(
                title: 'Developer',
                children: const [_TestCrashTile()],
              ),

            _buildSection(
              title: 'About',
              children: const [
                _SendFeedbackTile(),
                _PrivateByDesignTile(),
                _VersionTile(),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection({
    required String title,
    required List<Widget> children,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10),
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
                color: AppColors.textMuted,
              ),
            ),
          ),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                for (int i = 0; i < children.length; i++) ...[
                  children[i],
                  if (i < children.length - 1)
                    const Divider(
                      height: 1,
                      indent: 66,
                      color: AppColors.border,
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Mascot, your name (tap to change) and a line about your study so far.
class _ProfileCard extends StatefulWidget {
  const _ProfileCard();

  @override
  State<_ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends State<_ProfileCard> {
  static final _lastName = _Last<String>();
  static final _lastLectures = _Last<int>();

  String _name = _lastName.or('');
  int _lectures = _lastLectures.or(0);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final feed = context.read<RecordingFeed>();
    final name = await UserProfile.name();
    final lectures = await feed.total();
    if (!mounted) return;
    setState(() {
      _name = _lastName.remember(name);
      _lectures = _lastLectures.remember(lectures);
    });
  }

  Future<void> _editName() async {
    final controller = TextEditingController(text: _name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('What should I call you?'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(hintText: 'Your name'),
          onSubmitted: (value) => Navigator.of(ctx).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null) return;
    await UserProfile.setName(name);
    if (mounted) setState(() => _name = name.trim());
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.primary,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _editName,
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFF57049), Color(0xFFEC5A32)],
            ),
          ),
          child: Row(
            children: [
              // A white ring, or the coral mascot melts into the coral card.
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: AppColors.textOnPrimary,
                  borderRadius: BorderRadius.circular(26),
                ),
                child: SvgPicture.asset(
                  'assets/images/avatar_mascot.svg',
                  width: 56,
                  height: 56,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _name.isEmpty ? 'Add your name' : _name,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: AppColors.textOnPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _lectures == 0
                          ? 'Your first lecture is one tap away'
                          : '$_lectures lecture${_lectures == 1 ? '' : 's'} '
                                'recorded · all on this phone',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textOnPrimary.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.textOnPrimary.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.edit_rounded,
                  size: 17,
                  color: AppColors.textOnPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  /// The icon's colour; its tile is a soft tint of it.
  final Color color;

  const _SettingsTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.color = AppColors.primary,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 20, color: color),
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
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (onTap != null)
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textMuted,
              ),
          ],
        ),
      ),
    );
  }
}

/// Tells your AI what language the lecture is in, and what to write back in.
class _TranscriptionLanguageTile extends StatefulWidget {
  const _TranscriptionLanguageTile();

  @override
  State<_TranscriptionLanguageTile> createState() =>
      _TranscriptionLanguageTileState();
}

class _TranscriptionLanguageTileState
    extends State<_TranscriptionLanguageTile> {
  static final _lastLanguage = _Last<TranscriptionLanguage>();

  TranscriptionLanguage _language = _lastLanguage.or(
    TranscriptionLanguage.auto,
  );

  @override
  void initState() {
    super.initState();
    TranscriptionLanguage.load().then((language) {
      if (mounted) {
        setState(() => _language = _lastLanguage.remember(language));
      }
    });
  }

  Future<void> _pickLanguage() async {
    final picked = await showDialog<TranscriptionLanguage>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: AppColors.darkSurface,
        title: const Text('Lecture language'),
        children: [
          RadioGroup<TranscriptionLanguage>(
            groupValue: _language,
            onChanged: (value) => Navigator.of(ctx).pop(value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final language in TranscriptionLanguage.values)
                  RadioListTile<TranscriptionLanguage>(
                    value: language,
                    title: Text(language.label),
                    subtitle: Text(language.description),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    if (picked == null || picked == _language) return;
    await picked.save();
    if (mounted) setState(() => _language = picked);
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsTile(
      icon: Icons.translate_rounded,
      color: AppColors.inkLavender,
      title: 'Lecture language',
      subtitle: '${_language.label} · told to your AI when you share',
      onTap: _pickLanguage,
    );
  }
}

/// Joining a class, and what this phone is already in.
class _JoinClassTile extends StatefulWidget {
  const _JoinClassTile();

  @override
  State<_JoinClassTile> createState() => _JoinClassTileState();
}

class _JoinClassTileState extends State<_JoinClassTile> {
  List<EnrolledSubject> _mine = EnrolmentStore.cached;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await EnrolmentStore.read();
    if (!mounted) return;
    setState(() => _mine = EnrolmentStore.cached);
    // Only worth a round trip for somebody who has a class at all.
    if (_mine.isNotEmpty) {
      final fresh = await ClassServer.refresh();
      if (mounted) setState(() => _mine = fresh);
    }
  }

  /// What this says has to be true at a glance, because it is the only place
  /// the class shows up for a student who is not a CR.
  String get _subtitle {
    if (_mine.isEmpty) {
      return 'Your timetable, deadlines and lecture notes, shared';
    }
    final offered = ClassOffers.showing.length;
    if (offered > 0) {
      return '$offered new ${offered == 1 ? 'subject' : 'subjects'} to pick';
    }
    final waiting = _mine.where((s) => s.isWaiting).length;
    // This semester's. Last semester's are filed away, and counting them
    // would say "20 subjects" to somebody taking six.
    final running = _mine.where((s) => s.isApproved && !s.isEnded);
    final inList = running.length;
    if (inList == 0) {
      if (waiting == 0) return 'A new semester · pick your subjects';
      return '$waiting ${waiting == 1 ? 'subject' : 'subjects'} waiting for '
          'your CR';
    }
    final where = running.map((s) => s.className).toSet();
    final name = where.length == 1 ? where.first : '${where.length} classes';
    return waiting == 0
        ? '$inList ${inList == 1 ? 'subject' : 'subjects'} in $name'
        : '$inList in $name · $waiting still waiting';
  }

  @override
  Widget build(BuildContext context) => _SettingsTile(
    icon: _mine.isEmpty ? Icons.group_add_rounded : Icons.groups_rounded,
    color: AppColors.primary,
    title: _mine.isEmpty ? 'Join your class' : 'Your subjects',
    subtitle: _subtitle,
    onTap: () async {
      Feel.select();
      await context.push(AppRoutes.classJoin);
      await _load();
    },
  );
}

/// The door to the CR side. Says what it costs before it is opened.
class _BecomeCrTile extends StatefulWidget {
  const _BecomeCrTile();

  @override
  State<_BecomeCrTile> createState() => _BecomeCrTileState();
}

class _BecomeCrTileState extends State<_BecomeCrTile> {
  static final _lastStatus = _Last<CrStatus>();

  CrStatus _status = _lastStatus.or(CrStatus.unknown);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Only for a phone that has touched the class system at all. The majority
    // never will, and they should not cause a network call every time they
    // open Settings.
    //
    // This used to ask whether `_status` was already something other than
    // "none" — which it never was, because the only thing that sets it is the
    // call the check was preventing. A verified CR saw "Create a class"
    // forever.
    if (!await ClassServer.hasIdentity()) return;
    final status = await ClassServer.crStatus();
    // No answer is not "never asked". Whatever this said before still holds.
    if (status == null || !mounted) return;
    setState(() => _status = _lastStatus.remember(status));
  }

  @override
  Widget build(BuildContext context) {
    final (title, subtitle, icon, tint) = switch (_status.state) {
      CrState.waiting => (
        'Waiting for approval',
        'We are checking that you are the CR',
        Icons.hourglass_top_rounded,
        AppColors.inkSky,
      ),
      CrState.verified when _status.hasClass => (
        'Manage your class',
        'Subjects, the timetable, who is waiting to join',
        Icons.settings_rounded,
        AppColors.inkMint,
      ),
      CrState.verified => (
        'Create your class',
        'You are verified — set it up',
        Icons.verified_rounded,
        AppColors.inkMint,
      ),
      CrState.refused => (
        'Ask again',
        'Your last request was not approved',
        Icons.replay_rounded,
        AppColors.inkCoral,
      ),
      CrState.none => (
        'Create a class',
        'For CRs only · verify you are one',
        Icons.add_moderator_rounded,
        AppColors.textMuted,
      ),
    };

    return _SettingsTile(
      icon: icon,
      color: tint,
      title: title,
      subtitle: subtitle,
      onTap: () async {
        Feel.select();
        // A CR who already has a class wants the class, not the form they
        // filled in weeks ago.
        await context.push(
          _status.state == CrState.verified && _status.hasClass
              ? AppRoutes.classManage
              : AppRoutes.classCr,
        );
        await _load();
      },
    );
  }
}

/// How much lecture audio could go, without losing a single lecture.
class _FreeSpaceTile extends StatefulWidget {
  const _FreeSpaceTile();

  @override
  State<_FreeSpaceTile> createState() => _FreeSpaceTileState();
}

class _FreeSpaceTileState extends State<_FreeSpaceTile> {
  static final _lastBytes = _Last<int>();
  static final _lastCount = _Last<int>();

  int _bytes = _lastBytes.or(0);
  int _count = _lastCount.or(0);

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    final lectures = await const AudioCleanupService().freeable();
    if (!mounted) return;
    setState(() {
      _bytes = _lastBytes.remember(lectures.fold(0, (sum, l) => sum + l.bytes));
      _count = _lastCount.remember(lectures.length);
    });
  }

  @override
  Widget build(BuildContext context) => _SettingsTile(
    icon: Icons.sd_storage_rounded,
    color: AppColors.inkMint,
    title: 'Free up space',
    subtitle: _bytes == 0
        ? 'No lecture audio is taking up room'
        : '${AudioCleanupService.size(_bytes)} of audio from $_count '
              '${_count == 1 ? 'lecture' : 'lectures'} · notes are kept',
    onTap: () async {
      Feel.select();
      await context.push(AppRoutes.freeSpace);
      await _measure();
    },
  );
}

/// Reading your own notes on a laptop, for a lecture theatre where taking
/// your phone out looks like not paying attention.
class _LaptopTile extends StatelessWidget {
  const _LaptopTile();

  @override
  Widget build(BuildContext context) => _SettingsTile(
    icon: Icons.laptop_mac_rounded,
    color: AppColors.inkSky,
    title: 'Study on a laptop',
    subtitle: 'Send your notes to a browser for half an hour',
    onTap: () {
      Feel.select();
      context.push(AppRoutes.studyOnLaptop);
    },
  );
}

/// The way in to the study plan, showing what today asks of you.
class _StudyTimeTile extends StatefulWidget {
  const _StudyTimeTile();

  @override
  State<_StudyTimeTile> createState() => _StudyTimeTileState();
}

class _StudyTimeTileState extends State<_StudyTimeTile> {
  static final _lastBacklog = _Last<StudyBacklog>();
  static final _lastClassDay = _Last<bool>();

  StudyPlan _plan = StudyPlanStore.cached ?? const StudyPlan();
  StudyBacklog _backlog = _lastBacklog.or(const StudyBacklog.empty());
  bool _classDay = _lastClassDay.or(true);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final plan = await StudyPlanStore.read();
    final backlog = await StudyBacklog.read();
    final days = await sl<StudyReminderService>().classDays();
    if (!mounted) return;
    setState(() {
      _plan = plan;
      _backlog = _lastBacklog.remember(backlog);
      _classDay = _lastClassDay.remember(days.contains(DateTime.now().weekday));
    });
  }

  @override
  Widget build(BuildContext context) {
    final minutes = _plan.minutesFor(hasClasses: _classDay);
    return _SettingsTile(
      icon: Icons.self_improvement_rounded,
      color: AppColors.inkLavender,
      title: 'Daily study time',
      subtitle: !_plan.enabled
          ? 'Off — set the hours you mean to put in'
          : _backlog.isEmpty
          ? '${StudyPlan.say(minutes)} today · nothing waiting'
          : '${StudyPlan.say(minutes)} today · ${_backlog.total} '
                'lecture${_backlog.total == 1 ? '' : 's'} waiting',
      onTap: () async {
        await context.push(AppRoutes.studyTime);
        if (mounted) _load();
      },
    );
  }
}

class _ClearCacheTile extends StatefulWidget {
  const _ClearCacheTile();

  @override
  State<_ClearCacheTile> createState() => _ClearCacheTileState();
}

class _ClearCacheTileState extends State<_ClearCacheTile> {
  static final _lastBytes = _Last<int>();

  int _bytes = _lastBytes.or(0);
  bool _isWorking = false;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    final bytes = await AudioMergeService.cacheSize();
    if (mounted) setState(() => _bytes = _lastBytes.remember(bytes));
  }

  Future<void> _clear() async {
    if (_isWorking) return;
    if (_bytes == 0) {
      _showSnack('Nothing to clear.');
      return;
    }

    setState(() => _isWorking = true);
    final freed = await AudioMergeService.clearAllCaches();
    if (!mounted) return;

    setState(() {
      _bytes = 0;
      _isWorking = false;
    });
    _showSnack('Freed ${_format(freed)}.');
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  static String _format(int bytes) {
    if (bytes >= 1000000) return '${(bytes / 1000000).toStringAsFixed(1)} MB';
    if (bytes >= 1000) return '${(bytes / 1000).round()} KB';
    return '$bytes bytes';
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsTile(
      icon: Icons.cleaning_services_rounded,
      color: const Color(0xFFA66E0A),
      title: 'Clear share cache',
      subtitle: _bytes == 0
          ? 'Nothing cached — your recordings are not affected'
          : '${_format(_bytes)} of merged copies · recordings are kept',
      onTap: _isWorking ? null : _clear,
    );
  }
}

/// The way into the timetable, with a one-line summary of it.
class _TimetableCard extends StatefulWidget {
  const _TimetableCard();

  @override
  State<_TimetableCard> createState() => _TimetableCardState();
}

class _TimetableCardState extends State<_TimetableCard> {
  static const _ink = Color(0xFF7A5B0B);
  static final _lastSummary = _Last<String>();

  String _summary = _lastSummary.or('');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final timetable = context.read<TimetableDao>();
    final reminders = context.read<ClassReminderService>();
    final slots = await timetable.list();
    final on = await reminders.isEnabled();
    if (!mounted) return;
    setState(() {
      _summary = _lastSummary.remember(
        slots.isEmpty
            ? 'Get a nudge to record when class starts'
            : '${slots.length} class${slots.length == 1 ? '' : 'es'} a week · '
                  'reminders ${on ? 'on' : 'off'}',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.tintYellow,
      borderRadius: BorderRadius.circular(21),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await context.push(AppRoutes.timetable);
          if (mounted) _load();
        },
        child: SizedBox(
          height: 96,
          child: Row(
            children: [
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Timetable',
                      style: TextStyle(
                        color: _ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _summary,
                      maxLines: 2,
                      style: TextStyle(
                        color: _ink.withValues(alpha: 0.75),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              SvgPicture.asset(
                'assets/images/timetable.svg',
                width: 88,
                height: 88,
              ),
              const Icon(Icons.chevron_right_rounded, color: _ink),
              const SizedBox(width: 10),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the share sheet with a feedback note already written.
///
/// There is no server to post to, so feedback travels by whatever messaging
/// app the tester already uses. The prompts and the device details are filled
/// in, because "it didn't work" is not a reportable bug.
class _SendFeedbackTile extends StatelessWidget {
  const _SendFeedbackTile();

  Future<void> _send(BuildContext context) async {
    final feed = context.read<RecordingFeed>();
    final messenger = ScaffoldMessenger.of(context);

    try {
      await AppVersion.load();
      await FeedbackService.send(
        appVersion: AppVersion.full,
        recordingCount: await feed.total(),
        awaitingCount: await feed.awaitingCount(),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(ErrorMessages.from(e, action: 'send feedback'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsTile(
      icon: Icons.chat_bubble_rounded,
      color: AppColors.primary,
      title: 'Send feedback',
      subtitle: 'Email me what broke or what is missing',
      onTap: () => _send(context),
    );
  }
}

/// Entry to the privacy screen, showing the current answer rather than a
/// generic label — so the state is visible without opening it.
class _PrivacyTile extends StatefulWidget {
  const _PrivacyTile();

  @override
  State<_PrivacyTile> createState() => _PrivacyTileState();
}

class _PrivacyTileState extends State<_PrivacyTile> {
  DataConsent _consent = DataConsentStore.cached;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final consent = await DataConsentStore.read();
    if (mounted) setState(() => _consent = consent);
  }

  String get _subtitle {
    if (!AppConfig.canSend) {
      return 'This build cannot send anything — nothing to decide';
    }
    if (!_consent.usage) return 'Off — nothing leaves this phone';
    return _consent.courseDetails
        ? 'Counts and course names · your lectures never leave'
        : 'Counts only · your lectures never leave';
  }

  @override
  Widget build(BuildContext context) => _SettingsTile(
    icon: Icons.shield_rounded,
    color: AppColors.inkMint,
    title: 'Privacy & data',
    subtitle: _subtitle,
    onTap: () async {
      await context.push(AppRoutes.privacy);
      await _load();
    },
  );
}

/// The old "Private by design" claim, told accurately for whichever build
/// this is. A public build that still claimed "no internet permission" would
/// be the one lie that discredits everything else on the screen.
class _PrivateByDesignTile extends StatelessWidget {
  const _PrivateByDesignTile();

  @override
  Widget build(BuildContext context) => _SettingsTile(
    icon: Icons.lock_rounded,
    color: AppColors.inkMint,
    title: 'Private by design',
    subtitle: AppConfig.canSend
        ? 'No password, no email. Your recordings stay on this phone'
        : 'No account, no internet permission, nothing leaves this phone',
  );
}

/// Throws on purpose, to check crash reporting actually reaches Sentry.
///
/// Debug builds only. Verifying this any other way means waiting for a real
/// crash on somebody else's phone and hoping it arrives — which is exactly
/// the thing that cannot be left to hope.
class _TestCrashTile extends StatelessWidget {
  const _TestCrashTile();

  @override
  Widget build(BuildContext context) => _SettingsTile(
    icon: Icons.bolt_rounded,
    color: AppColors.error,
    title: 'Throw a test error',
    subtitle: CrashReporting.isOn
        ? 'Goes to Sentry · debug builds only'
        : 'Crash reporting is off — this will only be logged',
    onTap: () {
      // Sentry drops a repeat of an identical exception, so without
      // something unique in here the second tap looks like a broken pipeline
      // when it is actually deduplication working correctly.
      AppErrorHandler.report(
        Exception('Lecto test error ${DateTime.now().millisecondsSinceEpoch}'),
        StackTrace.current,
        context: 'manual test',
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            CrashReporting.isOn
                ? 'Sent to Sentry. Check the dashboard.'
                : 'Logged locally; crash reporting is off.',
          ),
        ),
      );
    },
  );
}

/// The version, and whether a newer one is waiting.
///
/// A sideloaded app has no store to nag on its behalf, so the one place
/// somebody might look has to actually answer the question rather than just
/// state a number.
class _VersionTile extends StatefulWidget {
  const _VersionTile();

  @override
  State<_VersionTile> createState() => _VersionTileState();
}

class _VersionTileState extends State<_VersionTile> {
  AppUpdate? _update;
  bool _checking = false;
  String _version = AppVersion.name;

  @override
  void initState() {
    super.initState();
    _readVersion();
    _look(force: false);
  }

  Future<void> _readVersion() async {
    final name = await AppVersion.load();
    if (!mounted || name == _version) return;
    setState(() => _version = name);
  }

  Future<void> _look({required bool force}) async {
    if (_checking) return;
    setState(() => _checking = true);
    final update = await UpdateChecker().check(force: force);
    if (!mounted) return;
    setState(() {
      _update = update;
      _checking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final update = _update;

    return _SettingsTile(
      icon: update == null ? Icons.info_rounded : Icons.system_update_rounded,
      color: update == null ? AppColors.textSecondary : AppColors.primary,
      title: update == null ? 'Version' : 'Lecto ${update.versionName} is out',
      subtitle: _checking
          ? 'Checking…'
          : update == null
          ? '$_version · up to date'
          : 'You have $_version · tap to get it'
                '${update.size.isEmpty ? '' : ' · ${update.size}'}',
      onTap: () async {
        Feel.select();
        if (update != null) {
          await UpdatePrompt.open(update);
          return;
        }
        final messenger = ScaffoldMessenger.of(context);
        await _look(force: true);
        if (!mounted) return;
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              _update == null
                  ? 'You are on the newest version.'
                  : 'Lecto ${_update!.versionName} is available.',
            ),
          ),
        );
      },
    );
  }
}
