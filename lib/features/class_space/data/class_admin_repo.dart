import 'package:flutter/foundation.dart';

import 'class_models.dart';
import 'class_server.dart';

/// A subject in the class, as the CR who made it sees it.
class ManagedSubject {
  const ManagedSubject({
    required this.id,
    required this.name,
    required this.color,
    required this.isLab,
    required this.slots,
    required this.enrolled,
    required this.waiting,
    required this.recorders,
    this.teacher,
  });

  final String id;
  final String name;
  final String? teacher;
  final String color;
  final bool isLab;
  final List<ClassSlot> slots;

  /// How many students the CR has let in.
  final int enrolled;

  /// How many are waiting to be let in. The only number that needs acting on.
  final int waiting;

  /// Who is named as responsible for recording this one.
  final List<String> recorders;

  /// A subject with nobody recording it is the gap that costs the class a
  /// lecture, and it is invisible unless the screen says so.
  bool get hasNobodyRecording => recorders.isEmpty;

  bool get hasNoTimetable => slots.isEmpty;
}

/// Somebody in the class, as the CR deciding about them sees it.
class Classmate {
  const Classmate({
    required this.userId,
    required this.name,
    required this.subjectId,
    required this.status,
    required this.isRecorder,
    required this.requestedAt,
  });

  final String userId;
  final String name;
  final String subjectId;
  final EnrolmentStatus status;
  final bool isRecorder;
  final DateTime requestedAt;

  bool get isWaiting => status == EnrolmentStatus.waiting;

  /// "20 min ago" — how long somebody has been waiting.
  ///
  /// Shown because the cost of approving by hand is a student sitting outside
  /// their own class, and a CR should be able to see it has been an hour.
  String get waitingFor {
    final minutes = DateTime.now().difference(requestedAt).inMinutes;
    if (minutes < 1) return 'just now';
    if (minutes < 60) return '$minutes min ago';
    final hours = minutes ~/ 60;
    if (hours < 24) return '$hours ${hours == 1 ? 'hour' : 'hours'} ago';
    final days = hours ~/ 24;
    return '$days ${days == 1 ? 'day' : 'days'} ago';
  }
}

/// The class a CR runs: its subjects, its timetable, and who is in it.
class ClassAdminRepo {
  const ClassAdminRepo();

  /// The class this phone is a CR of, with everything hanging off it.
  ///
  /// One round trip. A CR opens this on a phone in a corridor between
  /// lectures, and five sequential requests is five chances to show half a
  /// screen.
  Future<
    ({String id, String name, String joinCode, List<ManagedSubject> subjects})?
  >
  load() async {
    final client = ClassServer.client;
    final me = await ClassServer.signIn();
    if (client == null || me == null) return null;

    try {
      final crRows = await client
          .from('class_crs')
          .select('class_id, classes(id, name, join_code)')
          .eq('user_id', me)
          .limit(1);
      final list = crRows as List;
      if (list.isEmpty) return null;

      final cls = ((list.first as Map)['classes'] as Map)
          .cast<String, dynamic>();
      final classId = cls['id'] as String;

      final subjectRows = await client
          .from('class_subjects')
          .select(
            'id, name, teacher, color, is_lab, '
            'subject_slots(weekday, start_minute, end_minute, room), '
            'enrollments(user_id, status, is_recorder, '
            'profiles(display_name))',
          )
          .eq('class_id', classId)
          .order('name');

      final subjects = <ManagedSubject>[];
      for (final raw in (subjectRows as List)) {
        final row = (raw as Map).cast<String, dynamic>();
        final enrolments = (row['enrollments'] as List? ?? const [])
            .map((e) => (e as Map).cast<String, dynamic>())
            .toList();

        subjects.add(
          ManagedSubject(
            id: row['id'] as String,
            name: row['name'] as String,
            teacher: (row['teacher'] as String?)?.trim(),
            color: (row['color'] as String?) ?? '#6366F1',
            isLab: row['is_lab'] as bool? ?? false,
            slots: [
              for (final s in (row['subject_slots'] as List? ?? const []))
                ?ClassSlot.fromJson({
                  'weekday': (s as Map)['weekday'],
                  'start': s['start_minute'],
                  'end': s['end_minute'],
                  'room': s['room'],
                }),
            ],
            enrolled: enrolments.where((e) => e['status'] == 'approved').length,
            waiting: enrolments.where((e) => e['status'] != 'approved').length,
            recorders: [
              for (final e in enrolments)
                if (e['is_recorder'] == true)
                  ((e['profiles'] as Map?)?['display_name'] as String?)
                          ?.trim() ??
                      'someone',
            ],
          ),
        );
      }

      return (
        id: classId,
        name: cls['name'] as String,
        joinCode: cls['join_code'] as String,
        subjects: subjects,
      );
    } catch (e) {
      debugPrint('ClassAdmin: could not load the class ($e)');
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // Subjects
  // -------------------------------------------------------------------------

  Future<void> addSubject({
    required String classId,
    required String name,
    String? teacher,
    required String color,
    bool isLab = false,
  }) async {
    final client = ClassServer.client;
    if (client == null) throw const ClassError('No signal.');
    try {
      await client.from('class_subjects').insert({
        'class_id': classId,
        'name': name.trim(),
        if (teacher != null && teacher.trim().isNotEmpty)
          'teacher': teacher.trim(),
        'color': color,
        'is_lab': isLab,
      });
    } catch (e) {
      // The only conflict there is: the class already has a subject with this
      // name, which is worth saying plainly rather than "23505".
      throw ClassError(
        e.toString().contains('duplicate')
            ? 'Your class already has a subject called that.'
            : 'Could not add that subject. Try again.',
      );
    }
  }

  Future<void> editSubject({
    required String subjectId,
    required String name,
    String? teacher,
    String? color,
  }) async {
    final client = ClassServer.client;
    if (client == null) throw const ClassError('No signal.');
    try {
      await client
          .from('class_subjects')
          .update({
            'name': name.trim(),
            'teacher': teacher?.trim(),
            if (color != null) 'color': color,
          })
          .eq('id', subjectId);
    } catch (e) {
      throw const ClassError('Could not save that. Try again.');
    }
  }

  /// Remove a subject, and with it everybody's enrolment in it.
  Future<void> removeSubject(String subjectId) async {
    final client = ClassServer.client;
    if (client == null) throw const ClassError('No signal.');
    try {
      await client.from('class_subjects').delete().eq('id', subjectId);
    } catch (e) {
      throw const ClassError('Could not remove that subject.');
    }
  }

  // -------------------------------------------------------------------------
  // The timetable
  // -------------------------------------------------------------------------

  /// Replace a subject's weekly classes.
  ///
  /// Replaced rather than patched: the CR edits a whole week at once, and
  /// working out which of five rows changed is a way to end up with a lecture
  /// on the timetable twice.
  Future<void> setSlots({
    required String subjectId,
    required List<ClassSlot> slots,
  }) async {
    final client = ClassServer.client;
    if (client == null) throw const ClassError('No signal.');
    try {
      await client.from('subject_slots').delete().eq('subject_id', subjectId);
      if (slots.isEmpty) return;
      await client.from('subject_slots').insert([
        for (final s in slots)
          {
            'subject_id': subjectId,
            'weekday': s.weekday,
            'start_minute': s.startMinute,
            'end_minute': s.endMinute,
            if (s.room != null) 'room': s.room,
          },
      ]);
    } catch (e) {
      throw const ClassError('Could not save the timetable. Try again.');
    }
  }

  // -------------------------------------------------------------------------
  // Who is in
  // -------------------------------------------------------------------------

  /// Everybody who has asked for this subject, waiting first.
  Future<List<Classmate>> peopleIn(String subjectId) async {
    final client = ClassServer.client;
    if (client == null) return const [];
    try {
      final rows = await client
          .from('enrollments')
          .select(
            'user_id, status, is_recorder, requested_at, '
            'profiles(display_name)',
          )
          .eq('subject_id', subjectId);

      final people = [
        for (final raw in (rows as List))
          Classmate(
            userId: (raw as Map)['user_id'] as String,
            name:
                ((raw['profiles'] as Map?)?['display_name'] as String?)
                    ?.trim() ??
                'Someone',
            subjectId: subjectId,
            status: EnrolmentStatus.from(raw['status'] as String?),
            isRecorder: raw['is_recorder'] as bool? ?? false,
            requestedAt:
                DateTime.tryParse(
                  raw['requested_at'] as String? ?? '',
                )?.toLocal() ??
                DateTime.now(),
          ),
      ];

      people.sort(rosterOrder);
      return people;
    } catch (e) {
      debugPrint('ClassAdmin: could not read the roster ($e)');
      return const [];
    }
  }

  Future<void> approve(Classmate person) =>
      _set(person, {'status': 'approved', 'decided_at': _now()});

  /// Name somebody as a recorder for this subject, or take it back.
  Future<void> setRecorder(Classmate person, bool on) =>
      _set(person, {'is_recorder': on});

  Future<void> _set(Classmate person, Map<String, dynamic> values) async {
    final client = ClassServer.client;
    if (client == null) throw const ClassError('No signal.');
    try {
      await client
          .from('enrollments')
          .update(values)
          .eq('subject_id', person.subjectId)
          .eq('user_id', person.userId);
    } catch (e) {
      throw const ClassError('Could not save that. Try again.');
    }
  }

  /// Turn somebody down, or remove them from a subject.
  Future<void> remove(Classmate person) async {
    final client = ClassServer.client;
    if (client == null) throw const ClassError('No signal.');
    try {
      await client
          .from('enrollments')
          .delete()
          .eq('subject_id', person.subjectId)
          .eq('user_id', person.userId);
    } catch (e) {
      throw const ClassError('Could not remove them. Try again.');
    }
  }

  static String _now() => DateTime.now().toUtc().toIso8601String();
}

/// Waiting first, longest-waiting of those first, then everyone else by name.
///
/// The only part of the list that needs acting on should never have to be
/// scrolled to, and somebody locked out since this morning should come before
/// somebody who asked a minute ago.
int rosterOrder(Classmate a, Classmate b) {
  if (a.isWaiting != b.isWaiting) return a.isWaiting ? -1 : 1;
  if (a.isWaiting) return a.requestedAt.compareTo(b.requestedAt);
  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
}
