/// The last thing between a lecture and the network.
///
/// Every event goes through here before it is stored or sent. The rule the
/// app promises is simple — counts leave, content never does — but a promise
/// kept by remembering to keep it is a promise that breaks the first time
/// somebody adds a property in a hurry. So it is enforced here instead, and
/// tested.
///
/// The guard is deliberately blunt. It would rather drop a property that was
/// perfectly fine than let one word of a transcript out.
class TelemetryGuard {
  const TelemetryGuard._();

  /// Property names that may never carry a value, whatever is in them.
  ///
  /// These are the names content actually travels under in this codebase:
  /// notes, transcripts, task titles, WhatsApp message bodies and the people
  /// who sent them.
  static const blockedKeys = <String>{
    'title',
    'text',
    'body',
    'notes',
    'notes_markdown',
    'transcript',
    'full_transcript',
    'message',
    'messages',
    'sender',
    'sender_person',
    'content',
    'summary',
    'question',
    'answer',
    'name',
    'subject',
    'subject_name',
    'chat',
    'chat_name',
    'room',
    'path',
    'file',
    'file_path',
    'email',
    'phone',
  };

  /// A string longer than this is prose, and prose is content.
  ///
  /// Every legitimate string property in the taxonomy is a short code —
  /// 'share_abandoned', 'parse_failed', 'wifi'. Nothing real comes close.
  static const maxStringLength = 64;

  /// The only keys a course name may travel under, and only with the second
  /// consent. Named separately so that letting course names through is a
  /// deliberate act at one place rather than a judgement call at fifty.
  static const courseKeys = <String>{'course', 'course_code'};

  /// Strip anything that could carry content out of [props].
  ///
  /// [allowCourseNames] is the person's second yes. Without it a course name
  /// is treated like any other content and dropped.
  ///
  /// Returns a new map. Dropped keys are listed in [dropped] when given, so
  /// the "see what's been sent" screen can show that the guard did its job
  /// rather than silently swallowing things.
  static Map<String, Object?> clean(
    Map<String, Object?> props, {
    bool allowCourseNames = false,
    List<String>? dropped,
  }) {
    final safe = <String, Object?>{};

    props.forEach((key, value) {
      final lower = key.toLowerCase();

      if (courseKeys.contains(lower)) {
        if (!allowCourseNames) {
          dropped?.add(key);
          return;
        }
        // Falls through to the ordinary length check below: consent to share
        // a course name is not consent to share a paragraph.
      } else if (blockedKeys.contains(lower)) {
        dropped?.add(key);
        return;
      }
      if (value == null) return;

      if (value is String) {
        // A long string is prose no matter what it is called.
        if (value.length > maxStringLength || value.contains('\n')) {
          dropped?.add(key);
          return;
        }
        safe[key] = value;
        return;
      }

      if (value is num || value is bool) {
        safe[key] = value;
        return;
      }

      if (value is List) {
        // Lists of numbers are fine — a list of anything else is not worth
        // the risk of inspecting element by element.
        if (value.every((e) => e is num || e is bool)) {
          safe[key] = value;
        } else {
          dropped?.add(key);
        }
        return;
      }

      // Maps and everything else: refused. Nesting is where content hides.
      dropped?.add(key);
    });

    return safe;
  }

  /// Whether [props] would pass through untouched.
  static bool isClean(
    Map<String, Object?> props, {
    bool allowCourseNames = false,
  }) {
    final dropped = <String>[];
    clean(props, allowCourseNames: allowCourseNames, dropped: dropped);
    return dropped.isEmpty;
  }
}
