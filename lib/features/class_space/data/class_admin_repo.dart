import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../../../core/constants/app_constants.dart';
import '../../subjects/data/lab_subjects.dart';
import '../../timetable/services/timetable_import.dart';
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
    this.endedAs,
    this.endedAt,
  });

  final String id;
  final String name;
  final String? teacher;
  final String color;
  final bool isLab;
  final List<ClassSlot> slots;

  /// What the class was called when this subject ended. Null while it runs.
  final String? endedAs;
  final DateTime? endedAt;

  bool get isEnded => endedAs != null;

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
  String get waitingFor => agoFrom(requestedAt);
}

/// One class, as the CR running it sees it.
class ManagedClass {
  const ManagedClass({
    required this.id,
    required this.name,
    required this.joinCode,
    required this.subjects,
    this.ended = const [],
    this.webCode,
    this.members = const {},
    this.peopleWaiting = 0,
    this.others = const [],
  });

  final String id;
  final String name;

  /// What a student types into the app to ask to join.
  final String joinCode;

  /// What opens the class on the website, on a laptop or an iPhone. It reads
  /// and nothing else.
  final String? webCode;

  /// This semester's subjects: the ones with a timetable, people waiting and
  /// lectures to come. Everything a CR does day to day is about these.
  final List<ManagedSubject> subjects;

  /// Subjects of semesters that are over, newest first. Their lectures stay;
  /// one ended by mistake can be brought back.
  final List<ManagedSubject> ended;

  /// Everybody let into at least one subject: their id, and their name.
  final Map<String, String> members;

  /// People, not requests. One student asking for eleven subjects is one
  /// person at the door.
  final int peopleWaiting;

  /// The other classes this phone is a CR of. Rare, but somebody who runs two
  /// used to see one of them and no way to reach the second.
  final List<({String id, String name})> others;

  /// What a CR pastes into the class group.
  ///
  /// It says where the app comes from. "Join with the code ABC234" sent to
  /// somebody who has never heard of Lecto is a riddle, and somebody with an
  /// iPhone has to be told that they are not left out.
  String get invitation => [
    'Join $name on Lecto: the timetable, deadlines and lecture notes in one '
        'place.',
    '',
    'Android: get the app at ${AppConstants.site} and type the class code '
        '$joinCode',
    if (webCode != null)
      'iPhone or laptop: open ${AppConstants.site}/study and type $webCode',
  ].join('\n');
}

/// Somebody waiting to be let in, with everything they asked for.
///
/// One row per person rather than one per subject. A CR knows whether Bilal
/// is in their section, and should not be asked eleven times.
class Applicant {
  const Applicant({
    required this.userId,
    required this.name,
    required this.subjects,
    required this.requestedAt,
  });

  final String userId;
  final String name;

  /// The subjects they are waiting for: id and name.
  final List<({String id, String name})> subjects;

  /// The oldest of their requests still waiting.
  final DateTime requestedAt;
}

/// The class a CR runs: its subjects, its timetable, and who is in it.
///
/// Everything here either works or throws a [ClassError] with a sentence in
/// it. A CR who is shown an empty list when the truth was "no signal" does
/// something about it, and what they do is usually wrong.
class ClassAdminRepo {
  const ClassAdminRepo();

  static const _refused = 'Only a CR of this class can change that.';

  static Future<T> _ask<T>(
    Future<T> Function(SupabaseClient client, String me) question, {
    String? taken,
  }) => ClassServer.ask(question, taken: taken, refused: _refused);

  /// The class this phone is a CR of, with everything hanging off it. Null
  /// when it is not a CR of any.
  ///
  /// [classId] picks one, for somebody who runs more than one.
  Future<ManagedClass?> load({String? classId}) => _ask((client, me) async {
    final crRows = await client
        .from('class_crs')
        .select('class_id, classes(id, name, join_code, view_code)')
        .eq('user_id', me)
        .order('added_at', ascending: true);
    final classes = [
      for (final row in crRows)
        if (row['classes'] case final Map cls) cls.cast<String, dynamic>(),
    ];
    if (classes.isEmpty) return null;
    final cls = classes.firstWhere(
      (c) => c['id'] == classId,
      orElse: () => classes.first,
    );

    final subjectRows = await client
        .from('class_subjects')
        .select(
          'id, name, teacher, color, is_lab, ended_at, ended_as, '
          'subject_slots(weekday, start_minute, end_minute, room), '
          'enrollments(user_id, status, is_recorder, '
          'profiles(display_name))',
        )
        .eq('class_id', cls['id'] as String)
        // Ascending, explicitly: this client's `order` defaults to
        // descending, which listed a CR's ten subjects backwards and split
        // each lab from the course it belongs to.
        .order('name', ascending: true);

    final members = <String, String>{};
    final waiting = <String>{};
    for (final row in subjectRows) {
      for (final raw in (row['enrollments'] as List? ?? const [])) {
        final e = (raw as Map).cast<String, dynamic>();
        final userId = e['user_id'] as String?;
        if (userId == null) continue;
        if (e['status'] == 'approved') {
          members[userId] = _nameIn(e) ?? 'Someone';
        } else {
          waiting.add(userId);
        }
      }
    }

    return ManagedClass(
      id: cls['id'] as String,
      name: cls['name'] as String,
      joinCode: cls['join_code'] as String,
      webCode: _text(cls['view_code']),
      subjects: [
        for (final row in subjectRows)
          if (row['ended_at'] == null) _subject(row),
      ],
      ended:
          [
            for (final row in subjectRows)
              if (row['ended_at'] != null) _subject(row),
          ]..sort(
            (a, b) =>
                (b.endedAt ?? DateTime(0)).compareTo(a.endedAt ?? DateTime(0)),
          ),
      members: members,
      peopleWaiting: waiting.length,
      others: [
        for (final c in classes)
          if (c['id'] != cls['id'])
            (id: c['id'] as String, name: c['name'] as String),
      ],
    );
  });

  static ManagedSubject _subject(Map<String, dynamic> row) {
    final enrolments = (row['enrollments'] as List? ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>())
        .toList();

    return ManagedSubject(
      id: row['id'] as String,
      name: row['name'] as String,
      teacher: _text(row['teacher']),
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
      ]..sort(slotOrder),
      enrolled: enrolments.where((e) => e['status'] == 'approved').length,
      waiting: enrolments.where((e) => e['status'] != 'approved').length,
      recorders: [
        for (final e in enrolments)
          if (e['is_recorder'] == true) _nameIn(e) ?? 'someone',
      ],
      endedAs: row['ended_at'] == null
          ? null
          : _text(row['ended_as']) ?? 'An earlier semester',
      endedAt: DateTime.tryParse(row['ended_at'] as String? ?? '')?.toLocal(),
    );
  }

  // -------------------------------------------------------------------------
  // Semesters
  // -------------------------------------------------------------------------

  /// Move the class on: today's subjects end, filed under [endedAs] (its name
  /// until now, if not given), and the class is called [name] from now on.
  /// Returns how many subjects ended.
  Future<int> startNextTerm({
    required String classId,
    required String name,
    String? endedAs,
  }) => _ask((client, _) async {
    final row = await client.rpc(
      'start_next_term',
      params: {
        'p_class': classId,
        'p_name': name.trim(),
        'p_ended_as': _text(endedAs),
      },
    );
    return ((row as Map)['ended'] as num?)?.toInt() ?? 0;
  });

  /// Bring back a subject ended by mistake, with its timetable. Returns how
  /// many weekly classes came back with it.
  Future<int> reopenSubject(String subjectId) => _ask((client, _) async {
    final row = await client.rpc(
      'reopen_subject',
      params: {'p_subject': subjectId},
    );
    return ((row as Map)['slots'] as num?)?.toInt() ?? 0;
  });

  static String? _text(Object? value) {
    final text = value is String ? value.trim() : '';
    return text.isEmpty ? null : text;
  }

  static String? _nameIn(Map<String, dynamic> row) =>
      _text((row['profiles'] as Map?)?['display_name']);

  // -------------------------------------------------------------------------
  // Subjects
  // -------------------------------------------------------------------------

  static const _sameName = 'Your class already has a subject called that.';

  Future<void> addSubject({
    required String classId,
    required String name,
    String? teacher,
    required String color,
    bool isLab = false,
  }) => _ask(
    (client, _) => client.from('class_subjects').insert({
      'class_id': classId,
      'name': name.trim(),
      'teacher': _text(teacher),
      'color': color,
      'is_lab': isLab,
    }),
    taken: _sameName,
  );

  Future<void> editSubject({
    required String subjectId,
    required String name,
    String? teacher,
    String? color,
  }) => _must(
    (client) => client
        .from('class_subjects')
        .update({
          'name': name.trim(),
          'teacher': _text(teacher),
          'color': ?color,
        })
        .eq('id', subjectId)
        .select('id'),
    taken: _sameName,
  );

  /// How many lectures and announcements the class would lose with a subject.
  Future<({int lectures, int posts})> contentsOf(String subjectId) =>
      _ask((client, _) async {
        final answers = await Future.wait([
          for (final table in const ['lecture_posts', 'class_posts'])
            client.from(table).select('id').eq('subject_id', subjectId),
        ]);
        return (lectures: answers.first.length, posts: answers.last.length);
      });

  /// Remove a subject, and with it everybody's enrolment in it and every
  /// lecture shared for it.
  Future<void> removeSubject(String subjectId) => _ask(
    (client, _) => client.from('class_subjects').delete().eq('id', subjectId),
  );

  /// Change something that has to be there.
  ///
  /// The server does not call it an error when a rule hides the row or
  /// somebody has deleted it: it changes nothing and says it went well. Then
  /// the CR reads "Saved" about something that was not.
  Future<void> _must(
    Future<List<dynamic>> Function(SupabaseClient client) change, {
    String? taken,
  }) async {
    final rows = await _ask((client, _) => change(client), taken: taken);
    if (rows.isEmpty) {
      throw const ClassError(
        'That is not there any more. Pull down to see your class as it is '
        'now.',
      );
    }
  }

  /// Create a whole week at once, from a timetable the CR's AI read.
  ///
  /// The app already asks a student's own AI to turn a photo of the timetable
  /// into lines it can read; this points the same thing at the class. A CR
  /// has the timetable as a picture on their phone, and typing six courses
  /// and thirteen classes into a form is the kind of job that gets started
  /// and not finished.
  ///
  /// A course and its lab become two subjects, as they do everywhere else in
  /// the app: a lab has its own marks, so it gets its own folder.
  ///
  /// Existing subjects are reused by name rather than duplicated, and their
  /// times are replaced, so running this again after the timetable changes
  /// does the right thing instead of doubling everything. That also makes it
  /// safe to press again when the signal goes half way through.
  Future<({int subjects, int classes})> importWeek({
    required String classId,
    required List<ImportedClass> week,
  }) async {
    final courses = coursesIn(week);

    var known = await _names(classId);
    final missing = [
      for (final c in courses)
        if (matching(c, known) == null) c,
    ];
    if (missing.isNotEmpty) {
      await _ask(
        (client, _) => client.from('class_subjects').insert([
          for (final (i, c) in missing.indexed)
            {
              'class_id': classId,
              'name': c.name,
              'color': _colourFor(known.length + i),
              'is_lab': c.isLab,
            },
        ]),
        taken: _sameName,
      );
      known = await _names(classId);
    }

    var classes = 0;
    for (final course in courses) {
      final id = matching(course, known);
      if (id == null) continue;
      await setSlots(subjectId: id, slots: course.slots);
      classes += course.slots.length;
    }
    return (subjects: missing.length, classes: classes);
  }

  Future<List<({String id, String name, bool isLab})>> _names(String classId) =>
      _ask((client, _) async {
        final rows = await client
            .from('class_subjects')
            .select('id, name, is_lab')
            .eq('class_id', classId);
        return [
          for (final row in rows)
            (
              id: row['id'] as String,
              name: row['name'] as String,
              isLab: row['is_lab'] as bool? ?? false,
            ),
        ];
      });

  /// The subjects a pasted week holds, each with its classes. A course spelled
  /// two ways in one timetable is one course.
  ///
  /// The review screen shows this rather than grouping the lines its own way,
  /// so what a CR agrees to is what gets saved.
  static List<({String name, bool isLab, List<ClassSlot> slots})> coursesIn(
    List<ImportedClass> week,
  ) {
    final courses = <({String name, bool isLab, List<ClassSlot> slots})>[];
    for (final c in week) {
      final isLab = c.isLab || LabSubjects.soundsLikeLab(c.subject);
      final course = isLab ? LabSubjects.withoutLab(c.subject) : c.subject;
      final name = (isLab ? LabSubjects.labName(course) : course).trim();
      final slot = ClassSlot(
        weekday: c.weekday,
        startMinute: c.startMinute,
        endMinute: c.endMinute,
        room: c.room,
      );
      final same = courses
          .where(
            (o) => o.isLab == isLab && TimetableImport.sameCourse(o.name, name),
          )
          .firstOrNull;
      if (same == null) {
        courses.add((name: name, isLab: isLab, slots: [slot]));
      } else {
        same.slots.add(slot);
      }
    }
    return courses;
  }

  /// Which of the class's subjects this course is, if it has it already.
  static String? matching(
    ({String name, bool isLab, List<ClassSlot> slots}) course,
    List<({String id, String name, bool isLab})> known,
  ) {
    bool lab(({String id, String name, bool isLab}) s) =>
        s.isLab || LabSubjects.soundsLikeLab(s.name);
    // A CR may have ticked "This is a lab" and typed only the course's name.
    String full(({String id, String name, bool isLab}) s) =>
        lab(s) && !LabSubjects.soundsLikeLab(s.name)
        ? LabSubjects.labName(s.name)
        : s.name;

    final wanted = course.name.toLowerCase();
    for (final s in known) {
      if (full(s).trim().toLowerCase() == wanted) return s.id;
    }
    for (final s in known) {
      if (lab(s) == course.isLab &&
          TimetableImport.sameCourse(full(s), course.name)) {
        return s.id;
      }
    }
    return null;
  }

  /// The app's own subject palette, so an imported course looks like one the
  /// CR picked rather than an import.
  static const _palette = [
    '#5244e3',
    '#2e78e6',
    '#128b62',
    '#dc2626',
    '#7c3aed',
    '#0e7490',
    '#b45309',
    '#be185d',
  ];

  static String _colourFor(int index) => _palette[index % _palette.length];

  // -------------------------------------------------------------------------
  // The timetable
  // -------------------------------------------------------------------------

  /// Make a subject's week exactly [slots].
  ///
  /// The new classes go in before the old ones come out. It used to be the
  /// other way round, and losing the signal between the two emptied the
  /// timetable of everybody in the class. This way round the worst that can
  /// happen is a class listed twice until it is saved again, and phones only
  /// ever show it once.
  Future<void> setSlots({
    required String subjectId,
    required List<ClassSlot> slots,
  }) async {
    final have = await _ask(
      (client, _) => client
          .from('subject_slots')
          .select('id, weekday, start_minute, end_minute, room')
          .eq('subject_id', subjectId),
    );
    final change = slotChanges(have: have, want: slots);

    if (change.add.isNotEmpty) {
      await _ask(
        (client, _) => client.from('subject_slots').insert([
          for (final s in change.add)
            {
              'subject_id': subjectId,
              'weekday': s.weekday,
              'start_minute': s.startMinute,
              'end_minute': s.endMinute,
              'room': s.room,
            },
        ]),
      );
    }
    if (change.remove.isNotEmpty) {
      await _ask(
        (client, _) =>
            client.from('subject_slots').delete().inFilter('id', change.remove),
      );
    }
  }

  /// What has to be added and removed to turn the rows on the server into
  /// [want], leaving alone everything that is already right.
  @visibleForTesting
  static ({List<ClassSlot> add, List<String> remove}) slotChanges({
    required List<Map<String, dynamic>> have,
    required List<ClassSlot> want,
  }) {
    String key(int? day, int? start, int? end, String? room) =>
        '$day|$start|$end|${room ?? ''}';

    final spare = <String, List<String>>{};
    for (final row in have) {
      final k = key(
        (row['weekday'] as num?)?.toInt(),
        (row['start_minute'] as num?)?.toInt(),
        (row['end_minute'] as num?)?.toInt(),
        _text(row['room']),
      );
      (spare[k] ??= []).add(row['id'] as String);
    }

    final add = <ClassSlot>[];
    final seen = <String>{};
    for (final s in want) {
      final k = key(s.weekday, s.startMinute, s.endMinute, _text(s.room));
      if (!seen.add(k)) continue;
      final kept = spare[k];
      if (kept == null) {
        add.add(s);
      } else {
        // One of them stays. Any more are the same class listed twice.
        kept.removeAt(0);
      }
    }
    return (add: add, remove: [for (final ids in spare.values) ...ids]);
  }

  // -------------------------------------------------------------------------
  // Who is in
  // -------------------------------------------------------------------------

  /// Everybody waiting for anything in this class, longest first.
  Future<List<Applicant>> waitingFor(List<ManagedSubject> subjects) async {
    if (subjects.isEmpty) return const [];
    final rows = await _ask(
      (client, _) => client
          .from('enrollments')
          .select('user_id, subject_id, requested_at, profiles(display_name)')
          .inFilter('subject_id', [for (final s in subjects) s.id])
          .eq('status', 'pending')
          .order('requested_at', ascending: true),
    );
    return applicantsIn(rows, {for (final s in subjects) s.id: s.name});
  }

  @visibleForTesting
  static List<Applicant> applicantsIn(
    List<Map<String, dynamic>> rows,
    Map<String, String> subjectNames,
  ) {
    final people = <String, Applicant>{};
    for (final row in rows) {
      final userId = row['user_id'] as String;
      final subjectId = row['subject_id'] as String;
      final asked = _time(row['requested_at']);
      final so = people[userId];
      people[userId] = Applicant(
        userId: userId,
        name: _nameIn(row) ?? 'Someone',
        subjects: [
          ...?so?.subjects,
          (id: subjectId, name: subjectNames[subjectId] ?? 'A subject'),
        ],
        requestedAt: so != null && so.requestedAt.isBefore(asked)
            ? so.requestedAt
            : asked,
      );
    }
    return people.values.toList()
      ..sort((a, b) => a.requestedAt.compareTo(b.requestedAt));
  }

  /// Whether somebody of this name is in the class already, on another phone.
  ///
  /// A new phone is a new person to the server, so a student who changes
  /// theirs turns up at the door again with their old self still inside.
  static bool namesake(Applicant person, Map<String, String> members) {
    String plain(String name) =>
        name.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    final name = plain(person.name);
    return members.entries.any(
      (m) => m.key != person.userId && plain(m.value) == name,
    );
  }

  static DateTime _time(Object? value) =>
      DateTime.tryParse(value as String? ?? '')?.toLocal() ?? DateTime.now();

  /// Let [userIds] into everything they asked for out of [subjectIds], in one
  /// go. Returns how many requests that was.
  Future<int> approveWaiting({
    required List<String> subjectIds,
    required List<String> userIds,
  }) async {
    // By name rather than "whoever is waiting": somebody who asked after the
    // CR looked at the list has not been looked at. In batches, because the
    // names travel in the address of the request and an address has an end.
    const batch = 50;
    var done = 0;
    for (var i = 0; i < userIds.length; i += batch) {
      final some = userIds.sublist(i, min(i + batch, userIds.length));
      final rows = await _ask(
        (client, _) => client
            .from('enrollments')
            .update({'status': 'approved', 'decided_at': _now()})
            .inFilter('subject_id', subjectIds)
            .inFilter('user_id', some)
            .eq('status', 'pending')
            .select('user_id'),
      );
      done += rows.length;
    }
    return done;
  }

  /// Let this phone into [subjectIds] of a class it runs.
  Future<void> letMyselfIn(List<String> subjectIds) async {
    final me = await _ask((_, me) async => me);
    await approveWaiting(subjectIds: subjectIds, userIds: [me]);
  }

  /// Turn somebody down for everything they are waiting for.
  Future<void> refuse(Applicant person) => _ask(
    (client, _) => client
        .from('enrollments')
        .delete()
        .eq('user_id', person.userId)
        .eq('status', 'pending')
        .inFilter('subject_id', [for (final s in person.subjects) s.id]),
  );

  /// Everybody who has asked for this subject, waiting first.
  Future<List<Classmate>> peopleIn(String subjectId) async {
    final rows = await _ask(
      (client, _) => client
          .from('enrollments')
          .select(
            'user_id, status, is_recorder, requested_at, '
            'profiles(display_name)',
          )
          .eq('subject_id', subjectId),
    );
    return [
      for (final row in rows)
        Classmate(
          userId: row['user_id'] as String,
          name: _nameIn(row) ?? 'Someone',
          subjectId: subjectId,
          status: EnrolmentStatus.from(row['status'] as String?),
          isRecorder: row['is_recorder'] as bool? ?? false,
          requestedAt: _time(row['requested_at']),
        ),
    ]..sort(rosterOrder);
  }

  Future<void> approve(Classmate person) =>
      _set(person, {'status': 'approved', 'decided_at': _now()});

  /// Name somebody as a recorder for this subject, or take it back.
  Future<void> setRecorder(Classmate person, bool on) =>
      _set(person, {'is_recorder': on});

  Future<void> _set(Classmate person, Map<String, dynamic> values) => _must(
    (client) => client
        .from('enrollments')
        .update(values)
        .eq('subject_id', person.subjectId)
        .eq('user_id', person.userId)
        .select('user_id'),
  );

  /// Turn somebody down, or remove them from a subject.
  Future<void> remove(Classmate person) => _ask(
    (client, _) => client
        .from('enrollments')
        .delete()
        .eq('subject_id', person.subjectId)
        .eq('user_id', person.userId),
  );

  // -------------------------------------------------------------------------
  // The other CRs
  // -------------------------------------------------------------------------

  /// Everybody who runs this class.
  Future<List<({String userId, String name, bool isMe})>> crsOf(
    String classId,
  ) => _ask((client, me) async {
    final rows = await client
        .from('class_crs')
        .select('user_id, profiles(display_name)')
        .eq('class_id', classId)
        .order('added_at', ascending: true);
    return [
      for (final row in rows)
        (
          userId: row['user_id'] as String,
          name: _nameIn(row) ?? 'Someone',
          isMe: row['user_id'] == me,
        ),
    ];
  });

  /// Make somebody else a CR of this class too.
  ///
  /// A class with one CR is one broken phone away from having none: the place
  /// in the class lives on the phone, and nobody left in it could let anybody
  /// in, move a lecture or announce a quiz.
  Future<void> addCr({required String classId, required String userId}) => _ask(
    (client, _) => client.from('class_crs').insert({
      'class_id': classId,
      'user_id': userId,
    }),
    taken: 'They are already a CR of this class.',
  );

  Future<void> removeCr({required String classId, required String userId}) =>
      _ask(
        (client, _) => client
            .from('class_crs')
            .delete()
            .eq('class_id', classId)
            .eq('user_id', userId),
      );

  static String _now() => DateTime.now().toUtc().toIso8601String();
}

/// Monday first, then through the day.
int slotOrder(ClassSlot a, ClassSlot b) {
  final day = a.weekday.compareTo(b.weekday);
  return day != 0 ? day : a.startMinute.compareTo(b.startMinute);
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
