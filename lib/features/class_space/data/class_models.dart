/// What a class is, as this phone sees it.
///
/// Everything here comes from the server as JSON and is read defensively: a
/// student opens the app in a lecture theatre with one bar, and a missing
/// field has to mean "not that" rather than a crash on the Home screen.
library;

/// Whether a CR has approved you for a subject yet.
enum EnrolmentStatus {
  waiting,
  approved;

  /// A missing value means waiting.
  ///
  /// The opposite direction from the old membership flag, and deliberately:
  /// here an unreadable status must not hand somebody a class they were never
  /// approved for. Nothing is lost by waiting; something is lost by letting
  /// the wrong person read a lecture.
  static EnrolmentStatus from(String? wire) =>
      wire == 'approved' ? approved : waiting;

  String get wire => this == approved ? 'approved' : 'pending';
}

/// The days as a timetable writes them. 1 is Monday, matching DateTime.
const weekdayNames = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "8:30am", "12pm". The end of the last hour of the day is midnight, which
/// used to be printed as a second noon.
String clockTime(int minutes) {
  final h = (minutes ~/ 60) % 24;
  final m = minutes % 60;
  final hour = h % 12 == 0 ? 12 : h % 12;
  final suffix = h < 12 ? 'am' : 'pm';
  return m == 0
      ? '$hour$suffix'
      : '$hour:${m.toString().padLeft(2, '0')}$suffix';
}

/// "3 hours ago", in the largest unit that is true.
String agoFrom(DateTime then, {DateTime? now}) {
  final gap = (now ?? DateTime.now()).difference(then);
  if (gap.inMinutes < 1) return 'just now';
  if (gap.inMinutes < 60) return '${gap.inMinutes} min ago';
  if (gap.inHours < 24) {
    return gap.inHours == 1 ? '1 hour ago' : '${gap.inHours} hours ago';
  }
  return gap.inDays == 1 ? '1 day ago' : '${gap.inDays} days ago';
}

/// Where a CR says the class is going to be.
class ClassSlot {
  const ClassSlot({
    required this.weekday,
    required this.startMinute,
    required this.endMinute,
    this.room,
  });

  /// 1 = Monday, matching DateTime.
  final int weekday;
  final int startMinute;
  final int endMinute;
  final String? room;

  /// Whether somebody would have to be in two rooms at once.
  bool clashesWith(ClassSlot other) =>
      weekday == other.weekday &&
      startMinute < other.endMinute &&
      other.startMinute < endMinute;

  static ClassSlot? fromJson(Map<String, dynamic> json) {
    final weekday = (json['weekday'] as num?)?.toInt();
    final start = (json['start'] as num?)?.toInt();
    final end = (json['end'] as num?)?.toInt();
    // A slot with no day or no time is not a class, and putting it on the
    // timetable anyway would show a lecture at midnight on a Monday.
    if (weekday == null || start == null || end == null) return null;
    if (weekday < 1 || weekday > 7) return null;
    if (end <= start) return null;
    final room = (json['room'] as String?)?.trim();
    return ClassSlot(
      weekday: weekday,
      startMinute: start,
      endMinute: end,
      room: room == null || room.isEmpty ? null : room,
    );
  }

  Map<String, dynamic> toJson() => {
    'weekday': weekday,
    'start': startMinute,
    'end': endMinute,
    if (room != null) 'room': room,
  };
}

/// A subject this phone is enrolled in, or waiting to be.
class EnrolledSubject {
  const EnrolledSubject({
    required this.subjectId,
    required this.name,
    required this.classId,
    required this.className,
    required this.status,
    this.teacher,
    this.color = '#6366F1',
    this.isLab = false,
    this.isRecorder = false,
    this.isCr = false,
    this.slots = const [],
    this.endedAs,
    this.endedAt,
  });

  final String subjectId;
  final String name;
  final String classId;
  final String className;
  final EnrolmentStatus status;
  final String? teacher;
  final String color;
  final bool isLab;

  /// Named by the CR as responsible for recording this subject.
  final bool isRecorder;

  /// Whether this phone is a CR of the class the subject belongs to.
  final bool isCr;

  final List<ClassSlot> slots;

  /// What the class was called when this subject ended, like "BCS-6A". Null
  /// while it is still running. An ended subject keeps its lectures and
  /// announcements; it has no timetable, and the phone files it away.
  final String? endedAs;
  final DateTime? endedAt;

  bool get isApproved => status == EnrolmentStatus.approved;
  bool get isWaiting => status == EnrolmentStatus.waiting;
  bool get isEnded => endedAs != null;

  static EnrolledSubject? fromJson(Map<String, dynamic> json) {
    final id = json['subject_id'] as String?;
    final name = (json['subject'] as String?)?.trim();
    final classId = json['class_id'] as String?;
    if (id == null || classId == null || name == null || name.isEmpty) {
      return null;
    }
    final teacher = (json['teacher'] as String?)?.trim();
    final endedAs = (json['ended_as'] as String?)?.trim();
    return EnrolledSubject(
      subjectId: id,
      name: name,
      classId: classId,
      className: (json['class_name'] as String?)?.trim() ?? 'Your class',
      status: EnrolmentStatus.from(json['status'] as String?),
      teacher: teacher == null || teacher.isEmpty ? null : teacher,
      color: (json['color'] as String?) ?? '#6366F1',
      isLab: json['is_lab'] as bool? ?? false,
      isRecorder: json['is_recorder'] as bool? ?? false,
      isCr: json['is_cr'] as bool? ?? false,
      slots: [
        for (final raw in (json['slots'] as List? ?? const []))
          ?ClassSlot.fromJson((raw as Map).cast<String, dynamic>()),
      ],
      endedAs: endedAs == null || endedAs.isEmpty ? null : endedAs,
      endedAt: endedAs == null || endedAs.isEmpty
          ? null
          : DateTime.tryParse(json['ended_at'] as String? ?? '')?.toLocal(),
    );
  }

  Map<String, dynamic> toJson() => {
    'subject_id': subjectId,
    'subject': name,
    'class_id': classId,
    'class_name': className,
    'status': status.wire,
    if (teacher != null) 'teacher': teacher,
    'color': color,
    'is_lab': isLab,
    'is_recorder': isRecorder,
    'is_cr': isCr,
    'slots': [for (final s in slots) s.toJson()],
    if (endedAs != null) 'ended_as': endedAs,
    if (endedAt != null) 'ended_at': endedAt!.toUtc().toIso8601String(),
  };
}

/// A subject of a class somebody is already in, that they have not joined.
///
/// How a new semester reaches a class: the CR adds its subjects, and every
/// phone in the class offers them. Picking one lets them straight in.
class ClassOffer {
  const ClassOffer({
    required this.subjectId,
    required this.name,
    required this.classId,
    required this.className,
    this.teacher,
    this.color = '#6366F1',
    this.isLab = false,
  });

  final String subjectId;
  final String name;
  final String classId;
  final String className;
  final String? teacher;
  final String color;
  final bool isLab;

  static ClassOffer? fromJson(Map<String, dynamic> json) {
    final id = json['subject_id'] as String?;
    final name = (json['subject'] as String?)?.trim();
    final classId = json['class_id'] as String?;
    if (id == null || classId == null || name == null || name.isEmpty) {
      return null;
    }
    final teacher = (json['teacher'] as String?)?.trim();
    return ClassOffer(
      subjectId: id,
      name: name,
      classId: classId,
      className: (json['class_name'] as String?)?.trim() ?? 'Your class',
      teacher: teacher == null || teacher.isEmpty ? null : teacher,
      color: (json['color'] as String?) ?? '#6366F1',
      isLab: json['is_lab'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'subject_id': subjectId,
    'subject': name,
    'class_id': classId,
    'class_name': className,
    if (teacher != null) 'teacher': teacher,
    'color': color,
    'is_lab': isLab,
  };
}

/// What the class will probably be called next semester: "BCS-6A" becomes
/// "BCS-7A", "BSCS 6th A" becomes "BSCS 7th A". Only a guess for the CR to
/// correct, so a name with no number in it is handed back as it is.
String nextClassName(String name) {
  final match = RegExp(
    r'(\d+)(st|nd|rd|th)?',
    caseSensitive: false,
  ).allMatches(name).lastOrNull;
  if (match == null) return name;
  final next = int.parse(match.group(1)!) + 1;
  var suffix = match.group(2);
  if (suffix != null) {
    final ordinal = switch (next % 100) {
      11 || 12 || 13 => 'th',
      _ => switch (next % 10) {
        1 => 'st',
        2 => 'nd',
        3 => 'rd',
        _ => 'th',
      },
    };
    suffix = suffix == suffix.toUpperCase() ? ordinal.toUpperCase() : ordinal;
  }
  return name.replaceRange(match.start, match.end, '$next${suffix ?? ''}');
}

/// One subject on offer, as somebody deciding what they take sees it.
class SubjectOffer {
  const SubjectOffer({
    required this.id,
    required this.name,
    this.teacher,
    this.color = '#6366F1',
    this.isLab = false,
    this.status,
  });

  final String id;
  final String name;
  final String? teacher;
  final String color;
  final bool isLab;

  /// Null if they have not asked for this one. Otherwise where that ask got
  /// to, so the screen can say "asked" or "in" rather than offering it again.
  final EnrolmentStatus? status;

  static SubjectOffer? fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final name = (json['name'] as String?)?.trim();
    if (id == null || name == null || name.isEmpty) return null;
    final teacher = (json['teacher'] as String?)?.trim();
    final wire = json['status'] as String?;
    return SubjectOffer(
      id: id,
      name: name,
      teacher: teacher == null || teacher.isEmpty ? null : teacher,
      color: (json['color'] as String?) ?? '#6366F1',
      isLab: json['is_lab'] as bool? ?? false,
      status: wire == null ? null : EnrolmentStatus.from(wire),
    );
  }
}

/// A class as it looks to somebody who has just typed its code.
class ClassPreview {
  const ClassPreview({
    required this.id,
    required this.name,
    this.university,
    this.department,
    this.subjects = const [],
    this.member = false,
  });

  final String id;
  final String name;
  final String? university;
  final String? department;
  final List<SubjectOffer> subjects;

  /// Already in this class, from an earlier semester or another subject, so
  /// whatever they pick lets them straight in rather than waiting for the CR.
  final bool member;

  /// The subjects they have not already asked for.
  List<SubjectOffer> get onOffer =>
      subjects.where((s) => s.status == null).toList();

  static ClassPreview? fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final name = (json['name'] as String?)?.trim();
    if (id == null || name == null || name.isEmpty) return null;
    return ClassPreview(
      id: id,
      name: name,
      university: (json['university'] as String?)?.trim(),
      department: (json['department'] as String?)?.trim(),
      member: json['member'] as bool? ?? false,
      subjects: [
        for (final raw in (json['subjects'] as List? ?? const []))
          ?SubjectOffer.fromJson((raw as Map).cast<String, dynamic>()),
      ],
    );
  }
}

/// Where a would-be CR stands with the admin.
enum CrState {
  /// Never asked.
  none,

  /// Asked, and nobody has looked yet.
  waiting,

  /// Verified. May create a class.
  verified,

  /// Turned down, with a reason if one was given.
  refused;

  static CrState from(String? wire) => switch (wire) {
    'pending' => waiting,
    'approved' => verified,
    'refused' => refused,
    _ => none,
  };
}

/// The CR verification, as the person who asked sees it.
class CrStatus {
  const CrStatus({
    required this.state,
    this.askedAt,
    this.decidedAt,
    this.note,
    this.section,
    this.hasClass = false,
  });

  static const unknown = CrStatus(state: CrState.none);

  final CrState state;
  final DateTime? askedAt;
  final DateTime? decidedAt;

  /// What the admin said when turning them down, if anything.
  final String? note;

  /// The section they claimed, echoed back so the waiting screen can name it.
  final String? section;

  /// Whether this phone runs a class already: one it made, or one another CR
  /// or the admin gave it. Then there is a class to manage, not one to make.
  final bool hasClass;

  bool get mayCreate => state == CrState.verified && !hasClass;

  /// The same, for a phone that turns out to run a class.
  ///
  /// Nobody has to have asked for it. The second CR is appointed by the first
  /// and never filled in a form, so by their request alone they are a stranger
  /// and the class they run is out of their reach.
  CrStatus get running => CrStatus(
    state: CrState.verified,
    askedAt: askedAt,
    decidedAt: decidedAt,
    section: section,
    hasClass: true,
  );

  static CrStatus fromJson(Map<String, dynamic> json) => CrStatus(
    state: CrState.from(json['status'] as String?),
    askedAt: DateTime.tryParse(json['asked_at'] as String? ?? '')?.toLocal(),
    decidedAt: DateTime.tryParse(
      json['decided_at'] as String? ?? '',
    )?.toLocal(),
    note: (json['note'] as String?)?.trim(),
    section: (json['section'] as String?)?.trim(),
    hasClass: json['has_class'] as bool? ?? false,
  );
}

/// Something a CR told a subject, as the CR managing it sees it.
class Announcement {
  const Announcement({
    required this.id,
    required this.kind,
    required this.title,
    required this.author,
    required this.createdAt,
    this.body,
    this.dueAt,
    this.edited = false,
  });

  final String id;

  /// assignment | quiz | slides | cancelled | notice
  final String kind;
  final String title;
  final String? body;
  final DateTime? dueAt;
  final String author;
  final DateTime createdAt;
  final bool edited;

  static Announcement? fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final title = (json['title'] as String?)?.trim();
    if (id == null || title == null || title.isEmpty) return null;
    return Announcement(
      id: id,
      kind: (json['kind'] as String?) ?? 'notice',
      title: title,
      body: (json['body'] as String?)?.trim(),
      dueAt: DateTime.tryParse(json['due_at'] as String? ?? '')?.toLocal(),
      author: (json['author_name'] as String?)?.trim() ?? 'a CR',
      createdAt:
          DateTime.tryParse(json['created_at'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      edited: json['edited_at'] != null,
    );
  }
}
