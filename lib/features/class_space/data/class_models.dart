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

  bool get isApproved => status == EnrolmentStatus.approved;
  bool get isWaiting => status == EnrolmentStatus.waiting;

  static EnrolledSubject? fromJson(Map<String, dynamic> json) {
    final id = json['subject_id'] as String?;
    final name = (json['subject'] as String?)?.trim();
    final classId = json['class_id'] as String?;
    if (id == null || classId == null || name == null || name.isEmpty) {
      return null;
    }
    final teacher = (json['teacher'] as String?)?.trim();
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
  };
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
  });

  final String id;
  final String name;
  final String? university;
  final String? department;
  final List<SubjectOffer> subjects;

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

  /// Whether they have already made their class. One verification is one
  /// class, so a CR who has made theirs is not shown the form again.
  final bool hasClass;

  bool get mayCreate => state == CrState.verified && !hasClass;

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
