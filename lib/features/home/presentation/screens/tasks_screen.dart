import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/ui/motion.dart';
import '../../../../core/utils/calendar_days.dart';
import '../../../../core/utils/local_changes.dart';
import '../../../../shared/widgets/empty_state.dart';
import '../../../../shared/widgets/page_title.dart';
import '../../../class_space/presentation/pull_class.dart';
import '../../../recording/data/local/recording_dao.dart';
import '../../../recording/data/local/recording_feed.dart';
import '../../../subjects/data/subject_dao.dart';
import '../../data/home_digest.dart';
import '../widgets/home_task_row.dart';
import '../widgets/item_detail_sheet.dart';
import '../widgets/notice_row.dart';

/// Every task your lectures handed out.
///
/// Tasks are not entered by hand: they are the checklist items in each
/// lecture's notes, and ticking one here ticks it in those notes. To-dos are
/// grouped by how soon they are due — overdue, today, this week, later — so
/// the list reads as a plan rather than a pile.
class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key});

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> with ReloadsOnChange {
  late final HomeDigestBuilder _builder = HomeDigestBuilder(
    dao: context.read<RecordingDao>(),
    feed: context.read<RecordingFeed>(),
    subjects: context.read<SubjectDao>(),
  );

  List<HomeTask> _open = const [];

  /// Last term's, or as good as. Still there to be ticked off, and not counted
  /// among what there is to do.
  List<HomeTask> _old = const [];
  List<HomeTask> _done = const [];
  _View _view = _View.assignments;

  List<HomeTask> get _openAssignments =>
      _open.where((t) => t.isAssignment).toList();
  List<HomeTask> get _openTasks => _open.where((t) => !t.isAssignment).toList();
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    // Show the last digest straight away; the load below refreshes it.
    final cached = HomeDigestBuilder.last;
    if (cached != null) _apply(cached);
    _load();
  }

  @override
  Future<void> reload() => _load();

  Future<void> _refresh() async {
    await pullFromClass(context);
    if (mounted) await _load();
  }

  Future<void> _load() async {
    final digest = await _builder.build();
    if (!mounted) return;
    setState(() => _apply(digest));
  }

  void _apply(HomeDigest digest) {
    _open = digest.openTasks;
    _old = digest.oldTasks;
    _done = digest.tasks.where((task) => task.done).toList();
    _isLoading = false;
    // Open on whichever list has something in it, until the student picks.
    if (!_viewChosen) {
      _view = _openAssignments.isEmpty && _openTasks.isNotEmpty
          ? _View.tasks
          : _View.assignments;
    }
  }

  bool _viewChosen = false;

  Future<void> _toggle(HomeTask task) async {
    var changed = false;
    try {
      changed = await _builder.toggleTask(task);
    } catch (e) {
      debugPrint('TasksScreen: could not tick a task: $e');
    }
    if (!mounted) return;
    if (!changed) sayNotTicked(context);
    await _load();
  }

  /// Show what the task actually is.
  ///
  /// It used to open the lecture the task was found in, which answers a
  /// question nobody asked: a truncated title is tapped precisely because the
  /// rest of it is wanted.
  void _openDetail(HomeTask task) {
    ItemDetailSheet.showTask(
      context,
      task: task,
      onToggle: () => _toggle(task),
    );
  }

  /// [items] in due-date buckets, in order, skipping empty ones.
  List<(_Bucket, List<HomeTask>)> _buckets(List<HomeTask> items) {
    final groups = <_Bucket, List<HomeTask>>{};
    for (final task in items) {
      groups.putIfAbsent(_Bucket.of(task), () => []).add(task);
    }
    return [
      for (final bucket in _Bucket.values)
        if (groups[bucket] != null) (bucket, groups[bucket]!),
    ];
  }

  int get _dueThisWeek => _open.where((task) {
    final bucket = _Bucket.of(task);
    return bucket == _Bucket.today || bucket == _Bucket.week;
  }).length;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.primary),
              )
            : RefreshIndicator(
                color: AppColors.primary,
                onRefresh: _refresh,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 130),
                  children: [
                    const PageTitle(
                      title: 'Tasks',
                      // Was "Straight from your lecture notes", which stopped
                      // being true once a CR could post an assignment that
                      // belongs to no lecture at all.
                      subtitle: 'From your lectures and your class',
                    ),
                    const SizedBox(height: 18),
                    _ProgressHero(
                      open: _open.length,
                      done: _done.length,
                      dueThisWeek: _dueThisWeek,
                    ),
                    const SizedBox(height: 18),
                    if (_open.isEmpty && _done.isEmpty && _old.isEmpty)
                      const _EmptyTasks()
                    else ...[
                      _Segmented(
                        view: _view,
                        counts: {
                          _View.assignments: _openAssignments.length,
                          _View.tasks: _openTasks.length,
                          _View.done: _done.length,
                        },
                        onChanged: (v) => setState(() {
                          _view = v;
                          _viewChosen = true;
                        }),
                      ),
                      const SizedBox(height: 16),
                      ..._viewBody(),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  List<Widget> _viewBody() {
    final items = switch (_view) {
      _View.assignments => [
        ..._openAssignments,
        ..._old.where((t) => t.isAssignment),
      ],
      _View.tasks => [..._openTasks, ..._old.where((t) => !t.isAssignment)],
      _View.done => _done,
    };
    if (items.isEmpty) return [_Nothing(view: _view)];
    if (_view == _View.done) return _rows(items);
    return [
      for (final (bucket, tasks) in _buckets(items)) ...[
        _BucketLabel(bucket: bucket, count: tasks.length),
        ..._rows(tasks),
        const SizedBox(height: 8),
      ],
    ];
  }

  List<Widget> _rows(List<HomeTask> tasks) => [
    for (final task in tasks)
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: HomeTaskRow(
          task: task,
          onTap: () => _openDetail(task),
          onToggle: () => _toggle(task),
        ),
      ),
  ];
}

/// When a task is due, coarsely.
enum _Bucket {
  overdue('Overdue', AppColors.error),
  today('Today', AppColors.primary),
  week('This week', Color(0xFFA66E0A)),
  later('Later', AppColors.inkSky),
  undated('No date', AppColors.textMuted),
  old('A while ago', AppColors.textMuted);

  const _Bucket(this.label, this.color);
  final String label;
  final Color color;

  static _Bucket of(HomeTask task) {
    if (task.isOld()) return _Bucket.old;
    final due = task.dueAt;
    if (due == null) return _Bucket.undated;
    final days = daysFromToday(due);
    if (days < 0) return _Bucket.overdue;
    if (days == 0) return _Bucket.today;
    if (days < 7) return _Bucket.week;
    return _Bucket.later;
  }
}

/// How much is left, with a ring that fills as tasks get ticked.
class _ProgressHero extends StatelessWidget {
  final int open;
  final int done;
  final int dueThisWeek;

  const _ProgressHero({
    required this.open,
    required this.done,
    required this.dueThisWeek,
  });

  @override
  Widget build(BuildContext context) {
    final total = open + done;
    final progress = total == 0 ? 0.0 : done / total;

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
      decoration: BoxDecoration(
        color: AppColors.tintMint,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '$open',
                      style: const TextStyle(
                        fontSize: 52,
                        height: 1,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -2,
                        color: AppColors.inkMint,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Flexible(
                      child: Text(
                        'to do',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.inkMint,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  total == 0
                      ? 'Nothing assigned yet'
                      : '$dueThisWeek due this week · $done done',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.inkMint.withValues(alpha: 0.75),
                  ),
                ),
              ],
            ),
          ),
          // The clipboard, ringed by how much of it is ticked off.
          SizedBox(
            width: 104,
            height: 104,
            child: Stack(
              alignment: Alignment.center,
              children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: progress),
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.easeOutCubic,
                  builder: (context, value, _) => CustomPaint(
                    size: const Size.square(104),
                    painter: _RingPainter(progress: value),
                  ),
                ),
                SvgPicture.asset(
                  'assets/images/home_tasks.svg',
                  width: 78,
                  height: 78,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;

  const _RingPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(5);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..color = AppColors.inkMint.withValues(alpha: 0.12);
    canvas.drawArc(rect, 0, math.pi * 2, false, track);
    if (progress <= 0) return;
    final fill = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round
      ..color = AppColors.success;
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * progress, false, fill);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress;
}

/// Which list the Tasks tab is showing.
enum _View {
  assignments('Assignments'),
  tasks('Tasks'),
  done('Done');

  const _View(this.label);
  final String label;
}

/// "Assignments 3 | Tasks 5 | Done 2", as the dark pill switch.
class _Segmented extends StatelessWidget {
  final _View view;
  final Map<_View, int> counts;
  final ValueChanged<_View> onChanged;

  const _Segmented({
    required this.view,
    required this.counts,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        children: [
          for (final v in _View.values)
            Expanded(
              child: GestureDetector(
                onTap: () {
                  if (v != view) Feel.select();
                  onChanged(v);
                },
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: Motion.base,
                  curve: Motion.enter,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: v == view ? AppColors.navBar : Colors.transparent,
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        // Three equal segments and a count badge leave
                        // "Assignments" very little room on a narrow phone.
                        // Shrinking the word a little reads better than
                        // cutting it to "Assign…".
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            v.label,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: v == view
                                  ? AppColors.textOnPrimary
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                      if ((counts[v] ?? 0) > 0) ...[
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: v == view
                                ? AppColors.primary
                                : AppColors.surface,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            '${counts[v]}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: v == view
                                  ? AppColors.textOnPrimary
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// An empty list, said differently for each view.
class _Nothing extends StatelessWidget {
  final _View view;

  const _Nothing({required this.view});

  @override
  Widget build(BuildContext context) {
    final (art, tint, title, body) = switch (view) {
      _View.assignments => (
        'assets/images/home_tasks.svg',
        AppColors.tintPink,
        'No assignments due',
        'Graded work your lecturers set shows up here, with its due date.',
      ),
      _View.tasks => (
        'assets/images/day_off.svg',
        AppColors.tintMint,
        'No tasks left',
        'Reading and practice from your lectures lands here.',
      ),
      _View.done => (
        'assets/images/home_tasks.svg',
        AppColors.tintCream,
        'Nothing ticked off yet',
        'Tick something off and it moves here.',
      ),
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: EmptyState(
        illustration: art,
        tint: tint,
        title: title,
        body: body,
      ),
    );
  }
}

class _BucketLabel extends StatelessWidget {
  final _Bucket bucket;
  final int count;

  const _BucketLabel({required this.bucket, required this.count});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10, top: 4),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: bucket.color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            bucket.label.toUpperCase(),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
              color: bucket.color,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyTasks extends StatelessWidget {
  const _EmptyTasks();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(21),
        border: Border.all(color: AppColors.border),
      ),
      child: const Column(
        children: [
          Text(
            'No tasks yet',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: AppColors.textPrimary,
            ),
          ),
          SizedBox(height: 6),
          Text(
            'When a lecture hands out work, your AI lists it in the notes and '
            'it lands here — ready to tick off.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
