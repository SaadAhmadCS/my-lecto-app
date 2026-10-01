import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/recording/data/local/recording_database.dart';
import '../../features/study_time/data/study_backlog.dart';
import '../../features/timetable/data/timetable_dao.dart';
import 'data_consent.dart';
import 'telemetry.dart';
import 'telemetry_events.dart';

/// The once-a-day look back, which is where the interesting answers live.
///
/// Most events describe a tap. These two describe a *day*, and neither can be
/// recorded at the moment it happens:
///
///   * whether a class in the timetable actually got recorded is only knowable
///     once the class is over;
///   * how much has piled up is a number about the whole week, not an action.
///
/// Both are taken for yesterday, once, on the first launch of a new day. A
/// phone that is not opened for a week reports the days it can still see and
/// silently skips the rest — a guess about a day nobody opened the app on
/// would be worse than a gap.
class DailyReport {
  const DailyReport._();

  static const _lastRunKey = 'telemetryDailyReportDay';

  /// How many days back to fill in if the app has not been opened for a while.
  static const _catchUpDays = 7;

  /// A recording counts as covering a class if it starts within this of the
  /// class's own start. Students arrive late and press record late.
  static const _grace = Duration(minutes: 20);

  static Future<void> run({
    required TimetableDao timetable,
    DateTime? now,
  }) async {
    if (!Telemetry.i.isRecording) return;

    try {
      final today = now ?? DateTime.now();
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getString(_lastRunKey);
      final todayKey = _key(today);
      if (last == todayKey) return;

      await _backlog(today);
      await _classes(timetable: timetable, today: today, since: last);

      await prefs.setString(_lastRunKey, todayKey);
    } catch (e, stack) {
      debugPrint('DailyReport: skipped ($e)\n$stack');
    }
  }

  /// How much is waiting, and how stale the worst of it is.
  static Future<void> _backlog(DateTime today) async {
    final backlog = await StudyBacklog.read(now: today);
    final oldest = [...backlog.today, ...backlog.earlier]
        .map((l) => today.difference(l.recordedAt).inDays)
        .fold<int>(0, (a, b) => b > a ? b : a);

    await Telemetry.i.record(Ev.backlogSnapshot, {
      'waiting': backlog.total,
      'from_today': backlog.today.length,
      'minutes': backlog.minutes,
      'oldest_days': oldest,
    });
  }

  /// For every class that has finished since the last report: did a recording
  /// happen in its window?
  ///
  /// This is the whole of "why are classes missed". One person's answer is
  /// noise; the same 8am slot empty six weeks running is a finding.
  static Future<void> _classes({
    required TimetableDao timetable,
    required DateTime today,
    required String? since,
  }) async {
    final slots = await timetable.list();
    if (slots.isEmpty) return;

    final midnight = DateTime(today.year, today.month, today.day);
    final from =
        _parse(since) ?? midnight.subtract(const Duration(days: _catchUpDays));

    final db = await RecordingDatabase.database;
    final rows = await db.query(
      'recordings',
      columns: ['created_at', 'subject_id'],
      where: "status != 'recording' AND created_at >= ?",
      whereArgs: [from.toIso8601String()],
    );
    final recordings = rows
        .map(
          (r) => (
            at: DateTime.tryParse(r['created_at'] as String? ?? ''),
            subjectId: r['subject_id'] as String?,
          ),
        )
        .where((r) => r.at != null)
        .toList();

    final courseNames = DataConsentStore.cached.courseDetails;

    // Yesterday backwards to the last report, never today: a class later this
    // afternoon has not had its chance yet, and counting it as missed would
    // be a lie that quietly halves every attendance figure.
    for (
      var day = midnight.subtract(const Duration(days: 1));
      day.isAfter(from.subtract(const Duration(days: 1)));
      day = day.subtract(const Duration(days: 1))
    ) {
      for (final slot in slots.where((s) => s.weekday == day.weekday)) {
        final start = day.add(Duration(minutes: slot.startMinute));
        final end = day.add(Duration(minutes: slot.endMinute));

        final recorded = recordings.any(
          (r) =>
              r.at!.isAfter(start.subtract(_grace)) &&
              r.at!.isBefore(end.add(_grace)) &&
              (r.subjectId == null || r.subjectId == slot.subjectId),
        );

        await Telemetry.i.record(Ev.classOutcome, {
          'weekday': slot.weekday,
          'start_min': slot.startMinute,
          'minutes': slot.endMinute - slot.startMinute,
          'is_lab': slot.isLab,
          'reminder_on': slot.remind,
          'recorded': recorded,
          if (courseNames) 'course': slot.subjectName,
        });
      }
    }
  }

  static String _key(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')}';

  static DateTime? _parse(String? key) {
    if (key == null) return null;
    final parts = key.split('-');
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    return DateTime(year, month, day);
  }
}
