/// One item the students were asked to do: a task, or a graded assignment.
class NoteTask {
  /// What to do — for an assignment, its name.
  final String text;
  final bool done;

  /// Line index in the source markdown, so a tap can rewrite the right line.
  final int lineIndex;

  /// When it is due, if the lecture said. Assignments usually have one.
  final DateTime? due;

  /// Anything else the lecture said about it: how to submit, marks, format.
  final String? details;

  /// Where in the recording it was said, so the student can listen and check.
  final Duration? at;

  const NoteTask({
    required this.text,
    required this.done,
    required this.lineIndex,
    this.due,
    this.details,
    this.at,
  });
}

/// A quiz, test or exam the lecture mentioned.
class NoteQuiz {
  final String title;
  final DateTime? date;
  final String rawDate;

  /// What it covers, its format, what is allowed in — whatever was said.
  final String? details;

  /// Where in the recording it was announced.
  final Duration? at;

  const NoteQuiz({
    required this.title,
    required this.rawDate,
    this.date,
    this.details,
    this.at,
  });
}

/// A dated commitment pulled out of the notes.
class NoteDeadline {
  final DateTime? date;
  final String rawDate;
  final String description;

  const NoteDeadline({
    required this.rawDate,
    required this.description,
    this.date,
  });
}

/// A section the parser recognised the shape of but not the meaning.
///
/// Anything the AI wrote under a heading Lecto does not know lands here rather
/// than being dropped, so the student never loses part of their notes.
class NoteSection {
  final String title;
  final String body;

  const NoteSection({required this.title, required this.body});
}

/// A lecture's notes broken into the parts Lecto renders separately.
class ParsedNotes {
  final String? summary;
  final List<String> concepts;

  /// Ungraded work: reading, practice, things to look into.
  final List<NoteTask> tasks;

  /// Graded work the lecture set.
  final List<NoteTask> assignments;
  final List<NoteQuiz> quizzes;

  /// Announcements, instructions, rule changes — things not to miss.
  final List<String> important;

  /// What the teacher let slip about exams: what will come, the questions
  /// they like, the mistakes students make, what to be careful with.
  final List<String> examHints;

  /// The study guide: everything taught, topic by topic, as markdown with a
  /// `###` heading per topic.
  final String? studyGuide;
  final List<NoteDeadline> deadlines;
  final String? transcript;

  /// Content under headings Lecto does not recognise, in the order written.
  final List<NoteSection> extraSections;
  final String rawMarkdown;

  const ParsedNotes({
    required this.rawMarkdown,
    this.summary,
    this.concepts = const [],
    this.tasks = const [],
    this.assignments = const [],
    this.quizzes = const [],
    this.important = const [],
    this.examHints = const [],
    this.studyGuide,
    this.deadlines = const [],
    this.transcript,
    this.extraSections = const [],
  });

  /// True when the reply had recognisable structure worth rendering as UI.
  ///
  /// An untitled section is just loose prose, so it does not count — a reply
  /// that is one paragraph still renders as plain markdown.
  bool get isStructured =>
      summary != null ||
      concepts.isNotEmpty ||
      tasks.isNotEmpty ||
      assignments.isNotEmpty ||
      quizzes.isNotEmpty ||
      important.isNotEmpty ||
      examHints.isNotEmpty ||
      studyGuide != null ||
      deadlines.isNotEmpty ||
      extraSections.any((section) => section.title.isNotEmpty);

  bool get hasTranscript => transcript != null && transcript!.trim().isNotEmpty;
}

/// Turns an AI reply into [ParsedNotes].
///
/// Built against what the apps actually produce, not what the prompt asks for.
/// Copying a reply out of the Gemini or Claude app strips markdown, so headings
/// arrive as bare lines — "Summary" rather than "## Summary" — and bullets as
/// " * " rather than "- ". Matching is therefore done on normalised text and
/// accepts headings with or without markers, with emoji, numbering or trailing
/// colons, and with reasonable synonyms.
///
/// This file is also compiled to JavaScript for the study site, which iPhones
/// open. Safari before iOS 16.4 refuses a whole script over one lookbehind, so
/// there must never be a `(?<=` or `(?<!` in any pattern here.
class NotesParser {
  /// A heading written with markdown markers (`##` or `**bold**`).
  ///
  /// Bold only counts when it is the whole line and one piece: "**Quiz 1** —
  /// covers **everything**" is an item with two bold words in it, and reading
  /// it as a heading used to throw the quiz away.
  static final RegExp _markdownHeading = RegExp(
    r'^\s{0,3}(?:(#{1,6})\s+(.+?)|\*\*([^*]+)\*\*)\s*:?\s*$',
  );
  static final RegExp _task = RegExp(r'^\s*[-*+•]\s*\[( |x|X)\]\s*(.+)$');
  static final RegExp _bullet = RegExp(r'^\s*[-*+•]\s+(.+)$');

  // What can stand in front of a list item. A bullet has to be followed by a
  // space or a box, so `**bold**` and `-5` are left alone.
  static final RegExp _firstMark = RegExp(
    r'^[-*+•●▪◦‣–—](?=\s|\\?\[|[☐☑☒]|$)\s*',
  );
  static final RegExp _nextMark = RegExp(r'^[-*•●▪◦‣](?=\s|\\?\[|[☐☑☒]|$)\s*');
  static final RegExp _numberMark = RegExp(r'^\d{1,3}[.)](?=\s)\s*');

  /// A tick box however it was typed: `[ ]`, `[]`, `[x]`, `\[ \]`, `☐`.
  static final RegExp _looseBox = RegExp(
    r'^(?:\\?\[\s?([xX✓✔]?)\s?\\?\](?![(\[])|[☐☑☒])\s*',
  );

  /// Only the shapes that can mean nothing else, for sections where "[] — an
  /// empty list" is a perfectly good thing to say.
  static final RegExp _strictBox = RegExp(r'^\\?\[([ xX])\\?\]\s+');

  static final RegExp _words = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// Ruled lines left hanging at the end of a section.
  static final RegExp _rulesAtEnd = RegExp(r'(?:(?:^|\n)\s*[-*_]{3,}\s*)+$');

  static final RegExp _leadingDate = RegExp(
    r'^\**(\d{4}-\d{2}-\d{2}|\d{1,2}[/-]\d{1,2}[/-]\d{2,4})\**'
    r'\s*(?:[—–\-:]\s*)?(.*)$',
  );
  static final RegExp _isoDate = RegExp(r'\d{4}-\d{2}-\d{2}');

  static const _dayName =
      r'(?:\b(?:mon|tues?|wed(?:nes)?|thu(?:rs?)?|fri|sat(?:ur)?|sun)'
      r'(?:day)?,?\s*)';
  static const _oneDate = '$_dayName?\\**\\d{4}-\\d{2}-\\d{2}\\**';

  /// A date and the words that introduce it: "(due 2026-09-28)", "on Monday
  /// 2026-10-12", "2026-10-12 to 2026-10-16".
  static final RegExp _dateSaid = RegExp(
    r'[(\[]?\s*'
    r'(?:\**\b(?:due(?:\s+date)?|deadline|submission(?:\s+date)?|date)\b'
    r'\**\s*:?\**\s*)?'
    r'(?:\b(?:is|on|by|before)\s+)*'
    '$_oneDate(?:\\s*(?:to|until|till|through|and|[–—-])\\s*$_oneDate)?'
    '(?:\\s*\\($_dayName\\))?'
    r'\s*[)\]]?',
    caseSensitive: false,
  );
  static final RegExp _introducesDate = RegExp(
    r'^\W*(?:due|deadline|submission|date)\b',
    caseSensitive: false,
  );

  /// " — " between the parts of an item line, as the prompt asks for.
  static final RegExp _separator = RegExp(r'\s+[—–]\s+|\s+-\s+');

  /// Longest a bare line can be and still be treated as a heading.
  static const _maxHeadingChars = 60;
  static const _maxHeadingWords = 6;

  /// Deeper than any `#`: a bold line names something inside a section more
  /// often than it starts one.
  static const _boldLevel = 7;

  static ParsedNotes parse(String markdown) {
    // A reply that has been through Windows ends its lines in \r, which no
    // pattern here would match past. Line numbers are unchanged by this.
    final lines = markdown.replaceAll('\r', '').split('\n');

    final summaryLines = <String>[];
    final concepts = <String>[];
    final tasks = <_Draft>[];
    final assignments = <_Draft>[];
    final quizzes = <_Draft>[];
    final important = <String>[];
    final examHints = <String>[];
    final studyGuideLines = <String>[];
    final deadlines = <NoteDeadline>[];
    final transcriptLines = <String>[];
    final extraSections = <NoteSection>[];

    var section = _Section.none;
    var sectionLevel = 0;
    var extraTitle = '';
    final extraBody = <String>[];

    // Where the last piece of work was written, so what is indented under it
    // is read as more about it rather than as work of its own.
    _Draft? under;
    var underIndent = 0;
    var underLine = -1;

    // Whether this section's items have bullets at all. Some apps strip them.
    var marked = false;

    void flushExtra() {
      final body = extraBody.join('\n').replaceFirst(_rulesAtEnd, '').trim();
      if (_words.hasMatch(body) || extraTitle.isNotEmpty) {
        extraSections.add(NoteSection(title: extraTitle, body: body));
      }
      extraTitle = '';
      extraBody.clear();
    }

    void work(List<_Draft> list, String line, int i) {
      final lead = _lead(line, loose: true);
      if (!_isWork(lead.text)) return;

      final width = lead.indent.length;
      final parent = under;
      if (parent != null && !lead.boxed) {
        final nested = width >= underIndent + 2;
        // A line that simply carries on from the one above it.
        final wrapped = marked && !lead.marked && underLine == i - 1;
        if (nested || wrapped) {
          parent.add(lead.text);
          underLine = i;
          return;
        }
      }
      if (identical(list, tasks) && !lead.marked && !lead.boxed) {
        // Among bulleted tasks a loose sentence is a remark, not homework.
        // With no bullets anywhere it is homework that lost its bullet.
        if (marked || lead.text.endsWith(':')) return;
      }

      final item = _draft(
        lead.text,
        i,
        done: lead.done,
        fallback: identical(list, quizzes) ? 'Quiz or exam' : 'Assignment',
        split: !identical(list, tasks),
      );
      list.add(item);
      under = item;
      underIndent = width;
      underLine = i;
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final heading = _headingOf(line);

      if (heading != null) {
        final name = _normalize(heading.text);

        // Topic headings inside the lecture notes belong to them. Only a
        // heading naming another section of the reply ends the notes.
        if (section == _Section.studyGuide && !_endsStudyGuide(name)) {
          studyGuideLines.add('### ${_topicTitle(heading.text)}');
          continue;
        }

        final next = _sectionFor(name);
        final list = switch (section) {
          _Section.tasks => tasks,
          _Section.assignments => assignments,
          _Section.quizzes => quizzes,
          _ => null,
        };

        // "**Assignment 1: ER diagram**" under Assignments is an assignment,
        // not a second Assignments heading.
        final namesAnItem =
            list != null &&
            heading.level > 0 &&
            !_isPlainHeading(name) &&
            _isWork(heading.text) &&
            (next == section ||
                (next == _Section.none &&
                    sectionLevel > 0 &&
                    heading.level > sectionLevel &&
                    heading.level < _boldLevel));
        if (namesAnItem) {
          final item = _draft(
            heading.text,
            i,
            done: false,
            fallback: identical(list, quizzes) ? 'Quiz or exam' : 'Assignment',
            split: !identical(list, tasks),
          );
          list.add(item);
          under = item;
          // Every unticked line beneath it is about it, however indented.
          underIndent = -2;
          underLine = i;
          marked = true;
          continue;
        }

        // A bare line can be an item that lost its bullet: "Exam next week"
        // under Important is news, not the start of the Quizzes section.
        final isLooseItem =
            heading.level == 0 &&
            _isList(section) &&
            !marked &&
            !heading.text.endsWith(':') &&
            !_isPlainHeading(name) &&
            !_nextIsMarked(lines, i);

        if (!isLooseItem) {
          if (section == _Section.other) flushExtra();
          if (next == _Section.none) {
            // Unknown heading: keep it verbatim rather than losing what
            // follows.
            section = _Section.other;
            extraTitle = heading.text.trim();
          } else {
            section = next;
          }
          sectionLevel = heading.level;
          under = null;
          marked = false;
          continue;
        }
      }

      switch (section) {
        case _Section.summary:
          if (_words.hasMatch(line)) summaryLines.add(line.trim());
        case _Section.concepts:
          final item = _item(line);
          if (item != null) concepts.add(item);
        case _Section.tasks:
          work(tasks, line, i);
        case _Section.assignments:
          work(assignments, line, i);
        case _Section.quizzes:
          work(quizzes, line, i);
        case _Section.important:
          final item = _item(line);
          if (item != null) important.add(item);
        case _Section.examHints:
          final item = _item(line);
          if (item != null) examHints.add(item);
        case _Section.studyGuide:
          studyGuideLines.add(line);
        case _Section.deadlines:
          final deadline = _deadline(line);
          if (deadline != null) deadlines.add(deadline);
        case _Section.transcript:
          transcriptLines.add(line);
        case _Section.other:
          extraBody.add(line);
        case _Section.none:
          // Text before any heading — keep it as an untitled section.
          if (line.trim().isNotEmpty) extraBody.add(line);
      }

      if (!marked && _isList(section)) {
        final lead = _lead(line, loose: true);
        marked = (lead.marked || lead.boxed) && _words.hasMatch(lead.text);
      }
    }

    if (section == _Section.other || extraBody.isNotEmpty) flushExtra();

    // Checklist items sometimes appear with no Tasks heading at all. Lines
    // already read as assignments or quizzes are theirs, not tasks.
    if (tasks.isEmpty) {
      final taken = {
        for (final a in assignments) a.lineIndex,
        for (final q in quizzes) q.lineIndex,
      };
      for (var i = 0; i < lines.length; i++) {
        if (taken.contains(i)) continue;
        final lead = _lead(lines[i], loose: true);
        if (!lead.boxed || !lead.marked || !_isWork(lead.text)) continue;
        tasks.add(
          _draft(lead.text, i, done: lead.done, fallback: 'Task', split: false),
        );
      }
    }

    final transcript = transcriptLines.join('\n').trim();
    final studyGuide = _withTopicHeadings(
      studyGuideLines,
    ).replaceFirst(_rulesAtEnd, '').trim();

    return ParsedNotes(
      rawMarkdown: markdown,
      summary: summaryLines.isEmpty ? null : summaryLines.join('\n'),
      concepts: concepts,
      tasks: [for (final t in tasks) t.asTask],
      assignments: [for (final a in assignments) a.asTask],
      quizzes: [for (final q in quizzes) q.asQuiz],
      important: important,
      examHints: examHints,
      studyGuide: studyGuide.isEmpty ? null : studyGuide,
      deadlines: deadlines,
      transcript: _isMissingTranscript(transcript) ? null : transcript,
      extraSections: extraSections,
    );
  }

  /// Everything that stands in front of a list item, taken off it.
  ///
  /// Chat apps and people paste lists into lists, so one item turns up as
  /// "* * [x] Lab 3", "- [ ] [ ] Lab 3", "1. ☐ Lab 3" or "[ ] Lab 3". All of
  /// them are called "Lab 3"; showing the leftovers as part of the name is how
  /// the class ended up with an assignment called "* [x] Assignment 1".
  ///
  /// Only a box straight after the first bullet can be a tick the student
  /// made, because that is the only place the app ever writes one. A box
  /// further in came with the text, and is somebody else's opinion.
  static _Lead _lead(String line, {bool loose = false}) {
    final indent = RegExp(r'^\s*').stringMatch(line) ?? '';
    var rest = line.substring(indent.length);
    var marker = '';
    var marks = 0;
    var boxed = false;
    var done = false;

    while (rest.isNotEmpty) {
      final mark = marks == 0 && !boxed
          ? _firstMark.firstMatch(rest) ?? _numberMark.firstMatch(rest)
          : _nextMark.firstMatch(rest);
      if (mark != null) {
        if (marks == 0) marker = mark.group(0)!.trim();
        marks++;
        rest = rest.substring(mark.end);
        continue;
      }
      final box = (loose ? _looseBox : _strictBox).firstMatch(rest);
      if (box == null) break;
      if (!boxed) {
        done = marks <= 1 && box.group(1)?.toLowerCase() == 'x';
        boxed = true;
      }
      rest = rest.substring(box.end);
    }
    // "[ ] — due Friday": the dash belonged to a name that is not there.
    if (boxed) rest = rest.replaceFirst(RegExp(r'^[—–]\s+'), '');

    return _Lead(
      indent: indent,
      marker: marker,
      marks: marks,
      boxed: boxed,
      done: done,
      text: rest.trim(),
    );
  }

  /// Whether [text] says anything worth listing: not an empty box, a ruled
  /// line, "None", or the AI talking about its own instructions.
  static bool _isWork(String text) =>
      _words.hasMatch(text) && !_isNothing(text) && !_isInstructionLeak(text);

  static bool _isList(_Section section) => switch (section) {
    _Section.tasks ||
    _Section.assignments ||
    _Section.quizzes ||
    _Section.important ||
    _Section.examHints ||
    _Section.concepts ||
    _Section.deadlines => true,
    _ => false,
  };

  /// Whether the next line with anything on it is a bulleted one.
  static bool _nextIsMarked(List<String> lines, int from) {
    for (var i = from + 1; i < lines.length; i++) {
      if (lines[i].trim().isEmpty) continue;
      final lead = _lead(lines[i], loose: true);
      return lead.marked || lead.boxed;
    }
    return false;
  }

  /// A bullet's text, or the whole line when an app dropped the marker.
  static String? _item(String line) {
    final text = _lead(line).text;
    // "None" and friends: the AI saying a section is empty.
    return _isWork(text) ? text : null;
  }

  /// "Lab report 3 — due 2026-10-01 — submit on the portal, 10 marks", or
  /// "2026-09-28 — Quiz 2 on eigenvalues — covers ch 5, closed book".
  ///
  /// The name is the first part that says something other than a date, and
  /// everything else that was said is kept: a time ("due 2026-10-01 at 11:59
  /// pm") and a date in the middle of a sentence both used to be dropped.
  static _Draft _draft(
    String raw,
    int index, {
    required bool done,
    required String fallback,
    required bool split,
  }) {
    final (text, at) = splitTime(raw);
    if (!split) {
      return _Draft(_plain(text), lineIndex: index, done: done, at: at);
    }

    String? name;
    final said = <String>[];
    for (final part in text.split(_separator)) {
      final words = _withoutDate(part, isName: name == null);
      if (!_words.hasMatch(words)) continue;
      if (name == null) {
        name = _plain(words);
      } else {
        said.add(_plain(words));
      }
    }

    return _Draft(
      name ?? fallback,
      lineIndex: index,
      done: done,
      at: at,
      rawDate: _isoDate.firstMatch(text)?.group(0) ?? '',
      said: said,
    );
  }

  static String _plain(String text) => text.replaceAll('**', '').trim();

  /// [part] without the due date it carries, but with everything else it
  /// said. A date that is part of the sentence — "covers everything up to
  /// 2026-10-01" — stays where it is.
  static String _withoutDate(String part, {bool isName = false}) => part
      .replaceAllMapped(_dateSaid, (m) {
        final said = m.group(0)!;
        final atStart = part.substring(0, m.start).trim().isEmpty;
        final atEnd = part.substring(m.end).trim().isEmpty;
        return atStart || (isName && atEnd) || _introducesDate.hasMatch(said)
            ? ' '
            : said;
      })
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\s,;:–—-]+|[\s,;:–—-]+$'), '');

  static NoteDeadline? _deadline(String line) {
    final raw = _lead(line, loose: true).text;
    if (!_isWork(raw)) return null;
    final (text, _) = splitTime(raw);

    final dated = _leadingDate.firstMatch(text);
    if (dated != null && _words.hasMatch(dated.group(2)!)) {
      return NoteDeadline(
        rawDate: dated.group(1)!,
        description: dated.group(2)!.trim(),
        date: DateTime.tryParse(dated.group(1)!),
      );
    }

    // "Guest lecture — 2026-10-10": the date is just as good at the end.
    final iso = _isoDate.firstMatch(text)?.group(0);
    if (iso != null) {
      final words = _withoutDate(text, isName: true);
      if (_words.hasMatch(words)) {
        return NoteDeadline(
          rawDate: iso,
          description: words,
          date: DateTime.tryParse(iso),
        );
      }
    }
    return NoteDeadline(rawDate: '', description: text);
  }

  /// "[1:02:15]", "(42:10)" or "[at 0:42:10]": where in the recording a
  /// line was said. The prompt asks for one on every announcement, so the
  /// student can listen to the moment instead of trusting the AI.
  ///
  /// A stretch, "[1:02:15 – 1:05:00]", or two moments, "[0:42, 1:10]", give
  /// the first of them.
  static final RegExp _time = RegExp(
    r'\s*[\[(]\s*(?:at\s+)?((?:\d{1,2}:)?\d{1,2}:\d{2})'
    r'(?:\s*(?:[-–—,&]|to|and)\s*(?:\d{1,2}:)?\d{1,2}:\d{2})*\s*[\])]',
  );

  /// "due 2026-10-01 (23:59)": an hour of the day, not a moment in the
  /// recording.
  static final RegExp _clockAfterDate = RegExp(
    r'\d{4}-\d{2}-\d{2}\**\s*\(\s*(?:at\s+)?\d{1,2}:\d{2}\s*\)$',
  );

  /// [text] without its trailing time, and the time.
  static (String, Duration?) splitTime(String text) {
    final match = _time.allMatches(text).lastOrNull;
    if (match == null) return (text, null);
    if (_clockAfterDate.hasMatch(text.substring(0, match.end))) {
      return (text, null);
    }
    final parts = match.group(1)!.split(':').map(int.parse).toList();
    final at = parts.length == 3
        ? Duration(hours: parts[0], minutes: parts[1], seconds: parts[2])
        : Duration(minutes: parts[0], seconds: parts[1]);
    final rest = (text.substring(0, match.start) + text.substring(match.end))
        .trim()
        // The separator that stood before the time.
        .replaceAll(RegExp(r'\s*[—–-]\s*$'), '');
    return (rest, at);
  }

  /// The notes as the app keeps them: one bullet and one empty box in front
  /// of each piece of work, whatever the reply had there.
  ///
  /// Pasted notes start unticked because the AI cannot know what the student
  /// has done, however it marks the boxes. The same goes for a lecture that
  /// arrives from the class: the ticks in it are the sender's, not yours.
  static String untickAll(String markdown) {
    var inCode = false;
    return markdown
        .replaceAll('\r', '')
        .split('\n')
        .map((line) {
          if (line.trimLeft().startsWith('```')) inCode = !inCode;
          if (inCode) return line;
          final lead = _lead(line, loose: true);
          // Nothing but a box: an item with no text in it.
          if (!_words.hasMatch(lead.text)) return lead.boxed ? '' : line;
          if (lead.boxed) return _boxed(lead, done: false);
          return lead.marks > 1
              ? '${lead.indent}${lead.bullet} ${lead.text}'
              : line;
        })
        .join('\n');
  }

  static String _boxed(_Lead lead, {required bool done}) =>
      '${lead.indent}${lead.bullet} [${done ? 'x' : ' '}] ${lead.text}';

  /// A line about the prompt itself — "review the lecto_prompt.txt file" —
  /// which an AI sometimes lists as if it were part of the lecture.
  static bool _isInstructionLeak(String text) {
    final t = text.toLowerCase();
    return t.contains('lecto_prompt') ||
        t.contains('prompt.txt') ||
        t.contains('prompt file') ||
        t.contains('instructions file') ||
        t.contains('instruction file');
  }

  /// Restore topic headings a chat app stripped to bare lines.
  ///
  /// Copying from Gemini turns "### Entropy" into "Entropy". A short line
  /// that reads like a title — no sentence punctuation, no formula, not a
  /// bullet — followed by more text is taken as a topic heading again.
  static String _withTopicHeadings(List<String> lines) {
    final out = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final trimmed = line.trim();
      var hasMore = false;
      for (var j = i + 1; j < lines.length; j++) {
        if (lines[j].trim().isNotEmpty) {
          hasMore = true;
          break;
        }
      }
      final looksLikeTitle =
          trimmed.isNotEmpty &&
          trimmed.length <= 70 &&
          hasMore &&
          !trimmed.startsWith('#') &&
          !_bullet.hasMatch(line) &&
          !_task.hasMatch(line) &&
          RegExp(r'^[A-Z0-9]').hasMatch(trimmed) &&
          !RegExp(r'[.,;!?=$`]$').hasMatch(trimmed) &&
          !trimmed.contains('=') &&
          trimmed.split(RegExp(r'\s+')).length <= 10;
      if (looksLikeTitle) {
        // A blank line before the heading keeps markdown from gluing it to
        // the paragraph above.
        if (out.isNotEmpty && out.last.trim().isNotEmpty) out.add('');
        out.add('### ${_topicTitle(trimmed)}');
      } else {
        out.add(line);
      }
    }
    return out.join('\n');
  }

  /// "Topic 2: Entropy:" → "Entropy".
  static String _topicTitle(String heading) => heading
      .trim()
      .replaceFirst(
        RegExp(r'^topic\s*\d*\s*[:.\-–—]\s*', caseSensitive: false),
        '',
      )
      .replaceAll(RegExp(r':$'), '');

  /// The headings of the reply's other sections, which end the lecture
  /// notes. Anything else is a topic inside them.
  static bool _endsStudyGuide(String name) => const {
    'summary',
    'important',
    'exam hints',
    'assignments',
    'quizzes exams',
    'quizzes and exams',
    'quizzes',
    'tasks',
    'key concepts',
    'concepts',
    'glossary',
    'other dates',
    'dates',
    'deadlines',
    'transcript',
    'full transcript',
  }.contains(name);

  /// "None", and the ways an AI spells it out: "No quizzes or exams were
  /// mentioned in this lecture."
  ///
  /// Kept narrow on purpose. "None of the derivations will be asked" and "No
  /// extension will be given" are each worth more than anything else on the
  /// page, so only a sentence saying that the section is empty counts.
  static final RegExp _emptySection = RegExp(
    r'^(?:none|nothing|no (?:(?:new|specific|graded|ungraded|upcoming|other|'
    r'explicit|exam|important|further|additional|formal|or|and|assignments?|'
    r'homework|coursework|work|quiz|quizzes|exams?|tests?|tasks?|deadlines?|'
    r'dates?|hints?|tips?|announcements?|instructions?|reminders?|'
    r'assessments?|items?)(?: |$))+)'
    r'(?: ?(?:was|were|is|are|has been|have been|explicitly|specifically|'
    r'else|given|mentioned|announced|set|assigned|discussed|stated|'
    r'specified|provided|identified|noted|found|yet|so far|here|today|in|'
    r'during|for|by|at|on|this|the|lecture|lecturer|class|session|recording|'
    r'audio|part|section|segment|clip|transcript|teacher|instructor))*$',
  );

  static bool _isNothing(String text) {
    final t = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z ]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return const {'na', 'not mentioned', 'not applicable'}.contains(t) ||
        _emptySection.hasMatch(t);
  }

  /// Flip one checklist item and return the rewritten markdown.
  ///
  /// The markdown stays the source of truth, so a toggle survives into PDF
  /// export and search with no extra state to keep in step. A bullet with no
  /// box (an assignment an app stripped the box from) gains one.
  ///
  /// The item is looked for again rather than trusted to be on the line it
  /// was on: the notes may have been replaced since the screen was drawn, and
  /// ticking whatever now stands on line 14 is worse than doing nothing.
  /// Returns [markdown] itself when the item is not there any more.
  static String toggleTask(String markdown, NoteTask task) {
    final now = _allWork(parse(markdown));
    final found =
        now
            .where((t) => t.lineIndex == task.lineIndex && t.text == task.text)
            .firstOrNull ??
        now
            .where((t) => t.text == task.text && t.done == task.done)
            .firstOrNull;
    if (found == null) return markdown;
    return _tick(markdown, found.lineIndex, done: !task.done);
  }

  /// The ticks from [from] put on the same work in [to].
  ///
  /// When somebody in the class replaces a lecture's notes, the new ones
  /// arrive with every box empty. The work a student already finished is
  /// still finished.
  static String carryTicks({required String from, required String to}) {
    final done = {
      for (final t in _allWork(parse(from)))
        if (t.done) _normalize(t.text),
    }..remove('');
    if (done.isEmpty) return to;

    var out = to;
    for (final t in _allWork(parse(to))) {
      if (!t.done && done.contains(_normalize(t.text))) {
        out = _tick(out, t.lineIndex, done: true);
      }
    }
    return out;
  }

  static List<NoteTask> _allWork(ParsedNotes notes) => [
    ...notes.tasks,
    ...notes.assignments,
  ];

  static String _tick(String markdown, int index, {required bool done}) {
    final lines = markdown.split('\n');
    final line = lines[index].replaceAll('\r', '');
    final ending = lines[index].endsWith('\r') ? '\r' : '';
    final heading = _markdownHeading.firstMatch(line);
    lines[index] = heading != null
        ? '- [${done ? 'x' : ' '}] '
              '${(heading.group(2) ?? heading.group(3))!.trim()}$ending'
        : '${_boxed(_lead(line, loose: true), done: done)}$ending';
    return lines.join('\n');
  }

  /// The notes without their word-for-word transcript, decided the way
  /// [parse] decides it: any heading with "transcript" in it ("## Transcript",
  /// "**Full transcript**", "Transcript:") starts it.
  ///
  /// For whatever leaves the phone. Sharing a lecture with the class used to
  /// send the whole paste, so a teacher's every word went to the server and
  /// into forty other phones, when the student had been told only the notes
  /// go. The transcript runs to the next heading of a section Lecto knows
  /// (Summary, Tasks…). An unknown heading inside it, "Part 2" or a speaker's
  /// name, does not end it: cutting a little too much keeps a teacher's words
  /// off the server, and cutting too little does not.
  static String withoutTranscript(String markdown) {
    final lines = markdown.replaceAll('\r', '').split('\n');
    final out = <String>[];
    var section = _Section.none;
    for (final line in lines) {
      final heading = _headingOf(line);
      if (heading != null) {
        final name = _normalize(heading.text);
        final next = _sectionFor(name);
        // A topic in the lecture notes is part of them, as in [parse].
        final topic = section == _Section.studyGuide && !_endsStudyGuide(name);
        if (!topic && next != _Section.none) section = next;
      }
      if (section != _Section.transcript) out.add(line);
    }
    return out.join('\n').trimRight();
  }

  /// The same notes, with Lecto's section headings written as markdown.
  ///
  /// Chat apps strip formatting on the way out, so a reply pasted back in
  /// often arrives as "Summary" on a line of its own rather than "## Summary".
  /// That is fine for reading — the parser copes — but when the notes are sent
  /// back out to an AI, in an exam-prep pack, a wall of unmarked text is much
  /// harder for it to keep straight. This puts the markers back without
  /// touching a word of the content.
  static String withMarkdownHeadings(String markdown) {
    if (markdown.trim().isEmpty) return markdown;

    final out = <String>[];
    for (final line in markdown.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('#')) {
        out.add(line);
        continue;
      }
      final heading = _headingOf(line)?.text;
      if (heading != null &&
          _sectionFor(_normalize(heading)) != _Section.none) {
        out.add(
          '## ${heading.replaceAll(RegExp(r'^[*_`~\s]+|[*_`~\s:]+$'), '')}',
        );
      } else {
        out.add(line);
      }
    }
    return out.join('\n');
  }

  /// The heading [line] is, or null when it is not one.
  ///
  /// Accepts markdown headings anywhere, and bare lines only when they are
  /// short and name a section we know — otherwise ordinary prose would be
  /// mistaken for a heading.
  static _Heading? _headingOf(String line) {
    final markdown = _markdownHeading.firstMatch(line);
    if (markdown != null) {
      final hashes = markdown.group(1);
      return hashes == null
          ? _Heading(markdown.group(3)!.trim(), _boldLevel)
          : _Heading(markdown.group(2)!.trim(), hashes.length);
    }

    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.length > _maxHeadingChars) return null;
    if (_bullet.hasMatch(trimmed)) return null;
    if (trimmed.endsWith('.')) return null;

    final normalized = _normalize(trimmed);
    if (normalized.isEmpty) return null;
    if (normalized.split(' ').length > _maxHeadingWords) return null;
    if (_sectionFor(normalized) == _Section.none) return null;

    return _Heading(trimmed, 0);
  }

  /// Whether a heading does nothing but name a section — "Assignments",
  /// "Quizzes & Exams", "Upcoming tests" — as opposed to naming a thing in
  /// it, like "Assignment 1: ER diagram" or "Midterm exam".
  static bool _isPlainHeading(String name) =>
      name.split(' ').every(_headingWords.contains);

  static const _headingWords = {
    // The sections themselves.
    'summary', 'overview', 'tl', 'dr', 'tldr', 'concept', 'concepts', //
    'glossary', 'definition', 'definitions', 'term', 'terms', 'point',
    'points', 'idea', 'ideas', 'takeaway', 'takeaways', 'topic', 'topics',
    'task', 'tasks', 'action', 'item', 'items', 'do', 'todo', 'practice',
    'reading', 'assignment', 'assignments', 'homework', 'coursework',
    'graded', 'ungraded', 'work', 'quiz', 'quizzes', 'exam', 'exams', 'test',
    'tests', 'assessment', 'assessments', 'hint', 'hints', 'tip', 'tips',
    'focus', 'prep', 'preparation', 'question', 'questions', 'mistake',
    'mistakes', 'announcement', 'announcements', 'instruction',
    'instructions', 'reminder', 'reminders', 'heads', 'up', 'notice',
    'notices', 'miss', 'deadline', 'deadlines', 'due', 'date', 'dates',
    'transcript', 'study', 'guide', 'note', 'notes', 'explanation',
    // What people write around them.
    'a', 'about', 'and', 'be', 'brief', 'careful', 'class', 'common',
    'complete', 'core', 'covered', 'depth', 'detailed', 'discussed', 'don',
    'dont', 'for', 'full', 'important', 'in', 'key', 'lecture', 'likely',
    'list', 'main', 'mentioned', 'of', 'on', 'or', 'other', 'quick', 's',
    'short', 't', 'the', 'this', 'to', 'upcoming', 'what',
  };

  /// Strip markdown, numbering, emoji and punctuation for matching.
  static String _normalize(String raw) {
    var value = raw.toLowerCase();
    value = value.replaceAll(RegExp(r'[#*_`~]'), ' ');
    value = value.replaceFirst(RegExp(r'^\s*\d+\s*[.)]\s*'), ' ');
    value = value.replaceAll(RegExp(r'[^a-z0-9 ]'), ' ');
    return value.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static bool _isMissingTranscript(String transcript) {
    if (transcript.isEmpty) return true;
    final normalized = transcript.toLowerCase();
    return normalized.length < 80 && normalized.contains('too long');
  }

  /// Match on keywords rather than exact titles, since AI apps rarely use the
  /// exact heading they were asked for. Order matters: "Important dates" is
  /// deadlines, not Important.
  static _Section _sectionFor(String name) {
    if (name.isEmpty) return _Section.none;
    bool has(String term) => name.contains(term);
    bool word(String w) => RegExp('(^| )$w( |\$)').hasMatch(name);

    if (has('transcript')) return _Section.transcript;
    if (has('deadline') ||
        has('due date') ||
        has('important date') ||
        has('other date') ||
        name == 'dates' ||
        word('due')) {
      return _Section.deadlines;
    }
    // Before quizzes: "Exam hints" is advice about exams, not a list of them.
    if (has('hint') ||
        has('exam tip') ||
        has('exam focus') ||
        has('exam prep') ||
        has('mistake') ||
        has('be careful') ||
        has('what to focus') ||
        has('likely question')) {
      return _Section.examHints;
    }
    if (has('assignment') ||
        has('homework') ||
        has('coursework') ||
        has('graded')) {
      return _Section.assignments;
    }
    if (has('quiz') ||
        word('exam') ||
        word('exams') ||
        word('test') ||
        word('tests') ||
        has('midterm') ||
        has('assessment')) {
      return _Section.quizzes;
    }
    // "Important points" are key concepts, not announcements.
    if ((word('important') && !has('important point')) ||
        has('announcement') ||
        has('instruction') ||
        has('don t miss') ||
        has('dont miss') ||
        has('reminder') ||
        has('heads up')) {
      return _Section.important;
    }
    if (has('task') || has('action item') || has('to do') || has('todo')) {
      return _Section.tasks;
    }
    if (has('study guide') ||
        has('lecture note') ||
        has('detailed note') ||
        has('study note') ||
        has('class note') ||
        name == 'notes' ||
        has('in depth') ||
        has('detailed explanation')) {
      return _Section.studyGuide;
    }
    if (has('concept') ||
        has('glossary') ||
        has('definition') ||
        has('key point') ||
        has('important point') ||
        has('main point') ||
        has('key idea') ||
        has('takeaway') ||
        has('topic')) {
      return _Section.concepts;
    }
    if (has('summary') || has('overview') || has('tldr') || has('tl dr')) {
      return _Section.summary;
    }
    return _Section.none;
  }
}

/// A heading and how deep it is: 0 for a bare line, 1 to 6 for `#`s.
class _Heading {
  const _Heading(this.text, this.level);

  final String text;
  final int level;
}

/// A list item taken apart: what stood in front of it, and what it says.
class _Lead {
  const _Lead({
    required this.indent,
    required this.marker,
    required this.marks,
    required this.boxed,
    required this.done,
    required this.text,
  });

  final String indent;
  final String marker;

  /// How many bullets there were. More than one is a list pasted into a list.
  final int marks;
  final bool boxed;
  final bool done;
  final String text;

  bool get marked => marks > 0;

  /// The bullet to write it back with. Older versions of the app only know
  /// these four, and notes travel between phones.
  String get bullet =>
      const {'-', '*', '+', '•'}.contains(marker) ? marker : '-';
}

/// A piece of work while its lines are still being read.
class _Draft {
  _Draft(
    this.text, {
    required this.lineIndex,
    this.done = false,
    this.rawDate = '',
    this.at,
    List<String> said = const [],
  }) : _said = [...said];

  final String text;
  final int lineIndex;
  final bool done;
  String rawDate;
  Duration? at;
  final List<String> _said;

  /// A line written underneath this one, which is more about it.
  void add(String raw) {
    final (line, time) = NotesParser.splitTime(raw);
    at ??= time;

    var words = line;
    final date = NotesParser._isoDate.firstMatch(line)?.group(0);
    if (date != null) {
      final intro = NotesParser._dateSaid.firstMatch(line)?.group(0) ?? '';
      final onlyADate = !NotesParser._words.hasMatch(
        NotesParser._withoutDate(line, isName: true),
      );
      if (onlyADate || NotesParser._introducesDate.hasMatch(intro)) {
        if (rawDate.isEmpty) rawDate = date;
        if (rawDate == date) words = NotesParser._withoutDate(line);
      }
    }
    if (NotesParser._words.hasMatch(words)) {
      _said.add(NotesParser._plain(words));
    }
  }

  DateTime? get _date => rawDate.isEmpty ? null : DateTime.tryParse(rawDate);
  String? get _details => _said.isEmpty ? null : _said.join(' · ');

  NoteTask get asTask => NoteTask(
    text: text,
    done: done,
    lineIndex: lineIndex,
    due: _date,
    details: _details,
    at: at,
  );

  NoteQuiz get asQuiz => NoteQuiz(
    title: text,
    rawDate: rawDate,
    date: _date,
    details: _details,
    at: at,
  );
}

enum _Section {
  none,
  summary,
  concepts,
  tasks,
  assignments,
  quizzes,
  important,
  examHints,
  studyGuide,
  deadlines,
  transcript,
  other,
}
