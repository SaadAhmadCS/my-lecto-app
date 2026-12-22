import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/errors/error_messages.dart';
import '../../../../core/routes/app_router.dart';
import '../../data/semesters.dart';
import '../../data/subject_dao.dart';
import '../../../timetable/services/class_reminder_service.dart';
import '../subject_format.dart';
import '../widgets/create_subject_sheet.dart';
import '../../../../shared/widgets/page_title.dart';
import '../../../recording/data/local/recording_database.dart';
import '../../../timetable/data/class_slot.dart';
import '../../../timetable/data/timetable_dao.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/ui/motion.dart';

/// Subjects screen — organize lectures by subject/course.
///
/// Shows a grid of user-created subjects with color-coded cards.
/// Supports creating new subjects and viewing recordings per subject.
class SubjectsScreen extends StatefulWidget {
  const SubjectsScreen({super.key});

  @override
  State<SubjectsScreen> createState() => _SubjectsScreenState();
}

class _SubjectsScreenState extends State<SubjectsScreen> {
  late final SubjectDao _subjectDao = context.read<SubjectDao>();
  List<Map<String, dynamic>> _subjects = [];
  bool _isLoading = true;
  bool _hasError = false;
  bool _isGridView = true;

  static const _viewModePrefKey = 'subjectsGridView';

  @override
  void initState() {
    super.initState();
    _loadViewMode();
    _loadSubjects();
  }

  Future<void> _loadViewMode() async {
    final prefs = await SharedPreferences.getInstance();
    final isGrid = prefs.getBool(_viewModePrefKey);
    if (isGrid != null && mounted) setState(() => _isGridView = isGrid);
  }

  Future<void> _toggleViewMode() async {
    setState(() => _isGridView = !_isGridView);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_viewModePrefKey, _isGridView);
  }

  /// Each subject's soonest class, for the "next class" chip.
  Map<String, ClassSlot> _nextClass = const {};

  Future<void> _loadSubjects() async {
    // Keep what is on screen while refreshing; only a first load shows the
    // spinner.
    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    final timetable = context.read<TimetableDao>();
    try {
      final subjects = await _subjectDao.listSubjects(past: true);
      final slots = await timetable.list();

      final now = DateTime.now();
      final next = <String, ClassSlot>{};
      for (final slot in slots) {
        final current = next[slot.subjectId];
        if (current == null ||
            slot.nextStart(now).isBefore(current.nextStart(now))) {
          next[slot.subjectId] = slot;
        }
      }

      if (mounted) {
        setState(() {
          _subjects = subjects;
          _nextClass = next;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _hasError = true;
        });
      }
    }
  }

  Future<void> _showCreateDialog() async {
    final created = await showCreateSubjectSheet(context);
    if (created != null) _loadSubjects();
  }

  Future<void> _showEditDialog(Map<String, dynamic> subject) async {
    final saved = await showSubjectSheet(context, existing: subject);
    if (saved != null) _loadSubjects();
  }

  /// Give a course its own lab folder and open it.
  Future<void> _addLab(Map<String, dynamic> subject) async {
    final labId = await _subjectDao.labFor(subject['id'] as String);
    if (!mounted) return;
    await context.push('/subjects/$labId');
    if (mounted) _loadSubjects();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(bottom: false, child: _buildBody()),
    );
  }

  /// This semester's subjects; Unsorted is shown separately, last.
  List<Map<String, dynamic>> get _courses => _subjects
      .where(
        (s) =>
            s['id'] != RecordingDatabase.unsortedSubjectId &&
            s['endedAs'] == null,
      )
      .toList();

  /// Semesters that are over, the latest first, each with its subjects.
  List<({String label, List<Map<String, dynamic>> subjects})> get _past {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final s in _subjects) {
      final label = s['endedAs'] as String?;
      if (label == null || s['id'] == RecordingDatabase.unsortedSubjectId) {
        continue;
      }
      (groups[label] ??= []).add(s);
    }
    String latest(List<Map<String, dynamic>> list) => list
        .map((s) => s['endedAt'] as String? ?? '')
        .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
    final labels = groups.keys.toList()
      ..sort((a, b) => latest(groups[b]!).compareTo(latest(groups[a]!)));
    return [for (final l in labels) (label: l, subjects: groups[l]!)];
  }

  /// Which past semesters are open.
  final Set<String> _openPast = {};

  Map<String, dynamic>? get _unsorted {
    for (final s in _subjects) {
      if (s['id'] == RecordingDatabase.unsortedSubjectId) return s;
    }
    return null;
  }

  Widget _buildBody() {
    if (_isLoading && _subjects.isEmpty) {
      // The shape of the grid, so the real cards land where these were.
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 130),
        children: const [
          Skeleton(width: 180, height: 34, radius: 12),
          SizedBox(height: 10),
          Skeleton(width: 240, height: 16),
          SizedBox(height: 18),
          Skeleton(height: 128, radius: 24),
          SizedBox(height: 18),
          Row(
            children: [
              Expanded(child: Skeleton(height: 170, radius: 22)),
              SizedBox(width: 12),
              Expanded(child: Skeleton(height: 170, radius: 22)),
            ],
          ),
          SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Skeleton(height: 170, radius: 22)),
              SizedBox(width: 12),
              Expanded(child: Skeleton(height: 170, radius: 22)),
            ],
          ),
        ],
      );
    }

    if (_hasError) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'Could not load subjects',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: AppSpacing.base),
            OutlinedButton.icon(
              onPressed: _loadSubjects,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    final courses = _courses;
    final past = _past;
    final labs = courses.where((s) => s['isLab'] == true).length;
    final theory = courses.length - labs;
    final unsorted = _unsorted;
    // The hero counts every semester; the line under the title, this one.
    final lectures = _subjects.fold<int>(
      0,
      (sum, s) => sum + _recordingCount(s),
    );
    final lecturesNow = courses.fold<int>(
      0,
      (sum, s) => sum + _recordingCount(s),
    );
    final ownNow = courses.where((s) => s['classSubjectId'] == null).length;
    final totalMs = _subjects.fold<int>(
      0,
      (sum, s) => sum + ((s['totalDurationMs'] as int?) ?? 0),
    );

    final tiles = <Widget>[
      for (final subject in courses)
        _SubjectCard(
          subject: subject,
          nextClass: _nextClass[subject['id']],
          compact: !_isGridView,
          onTap: () => _openSubject(subject),
          onMore: () => _showSubjectMenu(subject),
        ),
      if (unsorted != null && _recordingCount(unsorted) > 0)
        _SubjectCard(
          subject: unsorted,
          compact: !_isGridView,
          isUnsorted: true,
          onTap: () => _openSubject(unsorted),
        ),
      _NewSubjectCard(compact: !_isGridView, onTap: _showCreateDialog),
    ];

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: _loadSubjects,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 130),
        children: [
          PageTitle(
            title: 'Subjects',
            subtitle: courses.isEmpty
                ? past.isEmpty
                      ? 'Your courses, and every lecture in them'
                      : 'A new semester. Add its subjects, or join your class'
                : [
                    '$theory course${theory == 1 ? '' : 's'}',
                    if (labs > 0) '$labs lab${labs == 1 ? '' : 's'}',
                    '$lecturesNow lecture${lecturesNow == 1 ? '' : 's'}',
                  ].join(' · '),
            trailing: _ViewToggle(isGrid: _isGridView, onTap: _toggleViewMode),
          ),
          const SizedBox(height: 18),
          _HoursHero(
            totalMs: totalMs,
            lectures: lectures,
            everySemester: past.isNotEmpty,
          ),
          const SizedBox(height: 18),
          ..._laidOut(tiles),
          if (ownNow > 0) ...[
            const SizedBox(height: 14),
            _NewSemesterCard(onTap: _startNewSemester),
          ],
          if (past.isNotEmpty) ...[
            const SizedBox(height: 26),
            const Padding(
              padding: EdgeInsets.only(left: 4, bottom: 10),
              child: Text(
                'Past semesters',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            for (final semester in past) ...[
              _PastHeader(
                label: semester.label,
                subjects: semester.subjects,
                open: _openPast.contains(semester.label),
                onTap: () => setState(() {
                  if (!_openPast.remove(semester.label)) {
                    _openPast.add(semester.label);
                  }
                }),
              ),
              if (_openPast.contains(semester.label)) ...[
                const SizedBox(height: 10),
                ..._laidOut([
                  for (final subject in semester.subjects)
                    _SubjectCard(
                      subject: subject,
                      compact: !_isGridView,
                      onTap: () => _openSubject(subject),
                      onMore: () => _showSubjectMenu(subject),
                    ),
                ]),
              ],
              const SizedBox(height: 10),
            ],
          ],
        ],
      ),
    );
  }

  /// [tiles] as a grid or a list, whichever they chose.
  List<Widget> _laidOut(List<Widget> tiles) => [
    if (_isGridView)
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        // A grid cell's height comes from its width, so the ratio has
        // to give way as the phone's font grows — otherwise the course
        // name and the next class no longer fit in the square.
        childAspectRatio:
            0.9 / MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.3),
        children: [
          for (var i = 0; i < tiles.length; i++)
            Appear(
              index: i,
              child: Pressable(scale: 0.96, child: tiles[i]),
            ),
        ],
      )
    else
      for (var i = 0; i < tiles.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Appear(
            index: i,
            child: Pressable(scale: 0.98, child: tiles[i]),
          ),
        ),
  ];

  /// The end of a semester, for subjects no class looks after.
  Future<void> _startNewSemester() async {
    final own = _courses.where((s) => s['classSubjectId'] == null).length;
    final fromClass = _courses.any((s) => s['classSubjectId'] != null);
    final label = await showDialog<String>(
      context: context,
      builder: (_) => _NewSemesterDialog(subjects: own, fromClass: fromClass),
    );
    if (label == null || !mounted) return;
    final reminders = context.read<ClassReminderService>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final filed = await Semesters.fileAway(label);
      // Their classes left the timetable, and the reminders with them.
      await reminders.reschedule();
      _openPast.remove(label);
      await _loadSubjects();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '$filed subject${filed == 1 ? '' : 's'} filed under $label. '
            'Every lecture is still there.',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(ErrorMessages.from(e, action: 'start a new semester')),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _bringBack(Map<String, dynamic> subject) async {
    await Semesters.bringBack(subject['id'] as String);
    await _loadSubjects();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${subject['name'] ?? 'It'} is back with this semester. Add its '
          'classes to the timetable if it still meets.',
        ),
      ),
    );
  }

  static int _recordingCount(Map<String, dynamic> subject) =>
      (subject['_count'] as Map<String, dynamic>?)?['recordings'] as int? ?? 0;

  Future<void> _openSubject(Map<String, dynamic> subject) async {
    await context.push('/subjects/${subject['id']}');
    // Recording counts may have changed
    if (mounted) _loadSubjects();
  }

  void _showSubjectMenu(Map<String, dynamic> subject) {
    showModalBottomSheet(
      useRootNavigator: true,
      context: context,
      backgroundColor: AppColors.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (subject['endedAs'] != null && subject['classSubjectId'] == null)
              ListTile(
                leading: const Icon(Icons.undo_rounded),
                title: const Text('Move back to this semester'),
                subtitle: Text('Out of ${subject['endedAs']}'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _bringBack(subject);
                },
              ),
            if (subject['endedAs'] != null && subject['classSubjectId'] != null)
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: Text('Ended with ${subject['endedAs']}'),
                subtitle: const Text(
                  'Your class filed it away. Its lectures stay here.',
                ),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(
                subject['isLab'] == true ? 'Edit lab' : 'Edit subject',
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _showEditDialog(subject);
              },
            ),
            if (subject['isLab'] != true &&
                subject['endedAs'] == null &&
                !_subjects.any((s) => s['labOf'] == subject['id']))
              ListTile(
                leading: const Icon(Icons.science_outlined),
                title: const Text('Add a lab folder'),
                subtitle: const Text('For a lab with its own teacher'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _addLab(subject);
                },
              ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline_rounded,
                color: AppColors.error,
              ),
              title: const Text(
                'Delete subject',
                style: TextStyle(color: AppColors.error),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _deleteSubject(subject);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteSubject(Map<String, dynamic> subject) async {
    final id = subject['id'] as String;
    // One the class fills. Deleting the folder would only move its lectures
    // to Unsorted, and the class would put an empty one back the next time
    // Lecto opened. Leaving the subject is what actually stops it.
    if (subject['classSubjectId'] != null) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.darkSurface,
          title: const Text('This subject comes from your class'),
          content: Text(
            'Deleting it here would bring it back the next time Lecto opens. '
            'To stop getting ${subject['name'] ?? 'it'}, leave it in Your class. '
            'The lectures you already have stay.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Open Your class'),
            ),
          ],
        ),
      );
      if (leave == true && mounted) {
        await context.push(AppRoutes.classJoin);
        _loadSubjects();
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.darkSurface,
        title: const Text('Delete subject?'),
        content: const Text(
          'Its recordings move to Unsorted and its classes leave the '
          'timetable. A lab of it stays as a folder of its own.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        if (!mounted) return;
        final reminders = context.read<ClassReminderService>();
        await _subjectDao.deleteSubject(id);
        // Its classes went with it, so their reminders must too.
        await reminders.reschedule();
        _loadSubjects();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                ErrorMessages.from(e, action: 'delete the subject'),
              ),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    }
  }
}

// ─── Pieces ────────────────────────────────────────────────────────

/// "Today 1:30 PM", "Tomorrow 9:00 AM", "Wed 11:00 AM".
String _nextLabel(BuildContext context, ClassSlot slot) {
  final now = DateTime.now();
  final next = slot.nextStart(now);
  final time = MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay.fromDateTime(next),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  final today = DateTime(now.year, now.month, now.day);
  final days = DateTime(
    next.year,
    next.month,
    next.day,
  ).difference(today).inDays;
  final day = switch (days) {
    0 => 'Today',
    1 => 'Tomorrow',
    _ => ClassSlot.weekdayShort[next.weekday - 1],
  };
  return '$day $time';
}

class _ViewToggle extends StatelessWidget {
  final bool isGrid;
  final VoidCallback onTap;

  const _ViewToggle({required this.isGrid, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      shape: const CircleBorder(side: BorderSide(color: AppColors.border)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: isGrid ? 'List view' : 'Grid view',
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(
              isGrid ? Icons.view_agenda_outlined : Icons.grid_view_rounded,
              size: 19,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Hours recorded across every course, with the binder illustration.
class _HoursHero extends StatelessWidget {
  final int totalMs;
  final int lectures;

  /// Whether past semesters are counted in, so it says so.
  final bool everySemester;

  const _HoursHero({
    required this.totalMs,
    required this.lectures,
    this.everySemester = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 128,
      decoration: BoxDecoration(
        color: AppColors.tintLavender,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Stack(
        children: [
          Positioned(
            right: 0,
            bottom: -6,
            child: SvgPicture.asset(
              'assets/images/home_subjects.svg',
              width: 132,
              height: 132,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 130, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  formatHours(totalMs),
                  style: const TextStyle(
                    fontSize: 38,
                    height: 1,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1.2,
                    color: AppColors.inkLavender,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  lectures == 0
                      ? 'of lectures recorded, so far'
                      : 'recorded across $lectures '
                            'lecture${lectures == 1 ? '' : 's'}'
                            '${everySemester ? ', every semester' : ''}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.inkLavender.withValues(alpha: 0.75),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One course, in its own colour. [compact] lays it out as a row.
class _SubjectCard extends StatelessWidget {
  final Map<String, dynamic> subject;
  final ClassSlot? nextClass;
  final bool compact;
  final bool isUnsorted;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  const _SubjectCard({
    required this.subject,
    required this.onTap,
    this.nextClass,
    this.compact = false,
    this.isUnsorted = false,
    this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final name = subject['name'] as String? ?? 'Untitled';
    final isLab = subject['isLab'] == true;
    final teacher = subject['teacher'] as String?;
    final color = isUnsorted
        ? AppColors.textSecondary
        : AppColors.fromHex(subject['color'] as String?);
    // A darker shade of the subject's colour, readable on its tint.
    final ink = Color.lerp(color, Colors.black, 0.35)!;
    final count =
        (subject['_count'] as Map<String, dynamic>?)?['recordings'] as int? ??
        0;
    final ms = (subject['totalDurationMs'] as int?) ?? 0;
    final awaiting = (subject['awaitingCount'] as int?) ?? 0;

    final meta = count == 0
        ? 'No lectures yet'
        : '$count lecture${count == 1 ? '' : 's'}'
              '${ms > 0 ? ' · ${formatHours(ms)}' : ''}';

    final badge = Hero(
      // Flies into the subject's own screen, where it lands as the big
      // rounded badge.
      tag: 'subject-badge-${subject['id']}',
      child: Container(
        width: 46,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.35),
              blurRadius: 12,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: isUnsorted || isLab
            ? Icon(
                isUnsorted ? Icons.inbox_rounded : ClassKindIcon.labIcon,
                color: AppColors.textOnPrimary,
                size: 22,
              )
            : Text(
                subjectInitials(name),
                style: const TextStyle(
                  color: AppColors.textOnPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.3,
                ),
              ),
      ),
    );

    // Lectures still waiting for notes from the student's AI.
    final needsAi = awaiting == 0
        ? null
        : Tooltip(
            message: '$awaiting need your AI',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(100),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.auto_awesome_rounded,
                    size: 11,
                    color: AppColors.textOnPrimary,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    '$awaiting',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: AppColors.textOnPrimary,
                    ),
                  ),
                ],
              ),
            ),
          );

    final next = nextClass == null
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.surface.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(100),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.schedule_rounded, size: 12, color: ink),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    _nextLabel(context, nextClass!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                ),
              ],
            ),
          );

    final title = Text(
      isUnsorted ? 'Unsorted' : name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 15.5,
        height: 1.2,
        fontWeight: FontWeight.w900,
        letterSpacing: -0.2,
        color: ink,
      ),
    );
    final subtitle = Text(
      isUnsorted ? '$meta · quick records' : teacher ?? meta,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: ink.withValues(alpha: 0.7),
      ),
    );

    return Material(
      color: color.withValues(alpha: isUnsorted ? 0.08 : 0.11),
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: () {
          Feel.tap();
          onTap();
        },
        onLongPress: onMore == null
            ? null
            : () {
                Feel.select();
                onMore!();
              },
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: EdgeInsets.all(compact ? 12 : 14),
          child: compact
              ? Row(
                  children: [
                    badge,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(child: title),
                              if (isLab) ...[
                                const SizedBox(width: 6),
                                _LabTag(ink: ink),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          subtitle,
                          if (next != null) ...[
                            const SizedBox(height: 6),
                            next,
                          ],
                        ],
                      ),
                    ),
                    ?needsAi,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        badge,
                        const Spacer(),
                        ?needsAi,
                        if (isLab && needsAi == null) _LabTag(ink: ink),
                      ],
                    ),
                    const Spacer(),
                    title,
                    const SizedBox(height: 3),
                    subtitle,
                    const SizedBox(height: 10),
                    next ??
                        Text(
                          isUnsorted
                              ? 'Move them into a course'
                              : 'No classes set',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: ink.withValues(alpha: 0.5),
                          ),
                        ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Marks a lab folder, so it reads apart from its theory course.
class _LabTag extends StatelessWidget {
  final Color ink;

  const _LabTag({required this.ink});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: ink,
        borderRadius: BorderRadius.circular(100),
      ),
      child: const Text(
        'LAB',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
          color: AppColors.textOnPrimary,
        ),
      ),
    );
  }
}

/// One semester that is over: its name and what is in it. Opens to show its
/// subjects.
class _PastHeader extends StatelessWidget {
  const _PastHeader({
    required this.label,
    required this.subjects,
    required this.open,
    required this.onTap,
  });

  final String label;
  final List<Map<String, dynamic>> subjects;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lectures = subjects.fold<int>(
      0,
      (sum, s) =>
          sum +
          ((s['_count'] as Map<String, dynamic>?)?['recordings'] as int? ?? 0),
    );
    final ms = subjects.fold<int>(
      0,
      (sum, s) => sum + ((s['totalDurationMs'] as int?) ?? 0),
    );
    final facts = [
      '${subjects.length} subject${subjects.length == 1 ? '' : 's'}',
      '$lectures lecture${lectures == 1 ? '' : 's'}',
      if (ms > 0) formatHours(ms),
    ].join(' · ');

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.tintLavender,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.inventory_2_outlined,
                  size: 20,
                  color: AppColors.inkLavender,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      facts,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedRotation(
                turns: open ? 0.25 : 0,
                duration: const Duration(milliseconds: 180),
                child: const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way to end a semester for subjects no class looks after.
class _NewSemesterCard extends StatelessWidget {
  const _NewSemesterCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        child: Row(
          children: const [
            Icon(
              Icons.school_outlined,
              size: 19,
              color: AppColors.textSecondary,
            ),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Semester over? File these subjects away',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
          ],
        ),
      ),
    ),
  );
}

/// Asks what to call the semester that ended, and says what happens.
class _NewSemesterDialog extends StatefulWidget {
  const _NewSemesterDialog({required this.subjects, required this.fromClass});

  /// How many of their own subjects would be filed away.
  final int subjects;

  /// Whether some of this semester's subjects come from a class, which
  /// moves on its own.
  final bool fromClass;

  @override
  State<_NewSemesterDialog> createState() => _NewSemesterDialogState();
}

class _NewSemesterDialogState extends State<_NewSemesterDialog> {
  late final _name = TextEditingController(text: Semesters.suggestName());

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.subjects;
    return AlertDialog(
      backgroundColor: AppColors.darkSurface,
      title: const Text('Start a new semester?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your $n subject${n == 1 ? '' : 's'} move${n == 1 ? 's' : ''} '
              'to Past semesters, with every lecture and note in '
              '${n == 1 ? 'it' : 'them'}. Their classes come off your '
              'timetable, so this semester\'s can go in.'
              '${widget.fromClass ? ' Subjects from your class move on their own when your CR starts the next semester.' : ''}',
              style: const TextStyle(height: 1.45),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: 'Call the semester that ended',
                hintText: 'Like 6th semester, or Fall 2026',
              ),
              onSubmitted: (_) => _done(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ValueListenableBuilder(
          valueListenable: _name,
          builder: (_, value, _) => TextButton(
            onPressed: value.text.trim().isEmpty ? null : _done,
            child: const Text('File them away'),
          ),
        ),
      ],
    );
  }
}

/// The last tile: add another course.
class _NewSubjectCard extends StatelessWidget {
  final bool compact;
  final VoidCallback onTap;

  const _NewSubjectCard({required this.compact, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final icon = Container(
      width: 46,
      height: 46,
      decoration: const BoxDecoration(
        color: AppColors.primary,
        shape: BoxShape.circle,
      ),
      child: const Icon(
        Icons.add_rounded,
        color: AppColors.textOnPrimary,
        size: 26,
      ),
    );
    const label = Text(
      'New subject',
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w900,
        color: AppColors.primary,
      ),
    );

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.35),
              width: 1.5,
            ),
          ),
          child: compact
              ? Row(children: [icon, const SizedBox(width: 12), label])
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [icon, const SizedBox(height: 10), label],
                ),
        ),
      ),
    );
  }
}
