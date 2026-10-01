import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/ui/motion.dart';
import '../../../shared/widgets/page_title.dart';
import '../data/study_backlog.dart';
import '../data/study_plan.dart';
import '../services/study_reminder_service.dart';

/// Set the hours you mean to study, and let the phone hold you to them.
class StudyTimeScreen extends StatefulWidget {
  const StudyTimeScreen({super.key, required this.reminders});

  final StudyReminderService reminders;

  @override
  State<StudyTimeScreen> createState() => _StudyTimeScreenState();
}

class _StudyTimeScreenState extends State<StudyTimeScreen> {
  StudyPlan _plan = const StudyPlan();
  StudyBacklog _backlog = const StudyBacklog.empty();
  Set<int> _classDays = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final plan = await StudyPlanStore.read();
    final backlog = await StudyBacklog.read();
    final days = await widget.reminders.classDays();
    if (!mounted) return;
    setState(() {
      _plan = plan;
      _backlog = backlog;
      _classDays = days;
      _loading = false;
    });
  }

  Future<void> _save(StudyPlan plan) async {
    setState(() => _plan = plan);
    await StudyPlanStore.write(plan);
    await widget.reminders.reschedule();
  }

  bool get _todayHasClasses => _classDays.contains(DateTime.now().weekday);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Study time')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                const PageTitle(
                  title: 'Keep the day from piling up',
                  subtitle:
                      'An hour tonight is worth three the week before a paper',
                ),
                const SizedBox(height: 18),
                _TodayCard(
                  plan: _plan,
                  hasClasses: _todayHasClasses,
                  backlog: _backlog,
                ),
                const SizedBox(height: 20),

                _Card(
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _plan.enabled,
                    onChanged: (on) => _save(_plan.copyWith(enabled: on)),
                    title: const Text(
                      'Remind me to study',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      _plan.enabled
                          ? 'A nudge when your study time starts'
                          : 'Off — nothing will be sent',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),

                if (_plan.enabled) ...[
                  const SizedBox(height: 20),
                  const _Label('On days with classes'),
                  _PlanCard(
                    minutes: _plan.classDayMinutes,
                    start: _plan.classDayStart,
                    // Two hours is already a lot after a full day of lectures.
                    maxMinutes: 300,
                    onMinutes: (m) => _save(_plan.copyWith(classDayMinutes: m)),
                    onStart: (t) => _save(_plan.copyWith(classDayStart: t)),
                  ),

                  const SizedBox(height: 20),
                  const _Label('On weekends and days off'),
                  _PlanCard(
                    minutes: _plan.freeDayMinutes,
                    start: _plan.freeDayStart,
                    maxMinutes: 480,
                    onMinutes: (m) => _save(_plan.copyWith(freeDayMinutes: m)),
                    onStart: (t) => _save(_plan.copyWith(freeDayStart: t)),
                  ),

                  const SizedBox(height: 20),
                  _Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _plan.catchUp,
                          onChanged: (on) => _save(_plan.copyWith(catchUp: on)),
                          title: const Text(
                            'One last nudge at night',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: Text(
                            'Only if today\'s lectures are still unread',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                        if (_plan.catchUp)
                          _TimeRow(
                            label: 'At',
                            time: StudyTime(_plan.catchUpHour, 0),
                            onPick: (t) =>
                                _save(_plan.copyWith(catchUpHour: t.hour)),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),
                  Text(
                    _classDays.isEmpty
                        ? 'No classes are in your timetable yet, so every day '
                              'counts as a day off. Import it and this splits '
                              'itself.'
                        : 'A day counts as a class day when your timetable has '
                              'something on it — ${_classDays.length} of the '
                              'seven do.',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

/// What today asks of you, and what is actually waiting.
class _TodayCard extends StatelessWidget {
  const _TodayCard({
    required this.plan,
    required this.hasClasses,
    required this.backlog,
  });

  final StudyPlan plan;
  final bool hasClasses;
  final StudyBacklog backlog;

  @override
  Widget build(BuildContext context) {
    final minutes = plan.minutesFor(hasClasses: hasClasses);
    final start = plan.startFor(hasClasses: hasClasses);

    // Past the hour you set, "2 h from 5:00 pm" reads like a promise the day
    // already broke. Say what is still true instead.
    final now = DateTime.now();
    final passed = now.isAfter(
      DateTime(now.year, now.month, now.day, start.hour, start.minute),
    );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.primary, Color(0xFFFF8A5C)],
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hasClasses ? 'TODAY · CLASS DAY' : 'TODAY · NO CLASSES',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
              color: Colors.white70,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            !plan.enabled
                ? 'No study time set'
                : passed
                ? '${StudyPlan.say(minutes)} — start when you can'
                : '${StudyPlan.say(minutes)} from ${start.label}',
            style: const TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            backlog.isEmpty
                ? 'Nothing waiting — you are up to date.'
                : '${backlog.line} · ${StudyPlan.say(backlog.minutes)} of lecture',
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.minutes,
    required this.start,
    required this.maxMinutes,
    required this.onMinutes,
    required this.onStart,
  });

  final int minutes;
  final StudyTime start;
  final int maxMinutes;
  final ValueChanged<int> onMinutes;
  final ValueChanged<StudyTime> onStart;

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'How long',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                ),
              ),
              Text(
                StudyPlan.say(minutes),
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: minutes.toDouble().clamp(30, maxMinutes.toDouble()),
            min: 30,
            max: maxMinutes.toDouble(),
            // Half-hour steps: nobody plans 47 minutes of revision.
            divisions: (maxMinutes - 30) ~/ 30,
            label: StudyPlan.say(minutes),
            onChanged: (v) => onMinutes(v.round()),
          ),
          _TimeRow(label: 'Starting at', time: start, onPick: onStart),
        ],
      ),
    );
  }
}

class _TimeRow extends StatelessWidget {
  const _TimeRow({
    required this.label,
    required this.time,
    required this.onPick,
  });

  final String label;
  final StudyTime time;
  final ValueChanged<StudyTime> onPick;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
          ),
        ),
        TextButton.icon(
          onPressed: () async {
            Feel.select();
            final picked = await showTimePicker(
              context: context,
              initialTime: TimeOfDay(hour: time.hour, minute: time.minute),
            );
            if (picked != null) onPick(StudyTime(picked.hour, picked.minute));
          },
          icon: const Icon(Icons.schedule_rounded, size: 18),
          label: Text(
            time.label,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }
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

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w900,
        letterSpacing: 1,
        color: AppColors.textMuted,
      ),
    ),
  );
}
