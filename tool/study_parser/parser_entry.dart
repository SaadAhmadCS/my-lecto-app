// The study site's copy of the notes parser — which is to say, no copy at all.
//
// The site has to turn a published lecture's markdown into the same tasks,
// assignments, quizzes, deadlines and study guide that the app shows, or a
// student would see one thing on their phone and another on the lab PC and
// stop trusting both. Rewriting NotesParser in JavaScript would guarantee
// that, slowly, through seven hundred lines of regular expressions nobody
// would remember to keep in step.
//
// So this compiles the real one instead. `dart compile js` turns the parser
// into a .js file the page loads, and the only thing written twice is the
// shape of the JSON below.
//
// Built by tool/build_study_parser.ps1, which also checks the output still
// parses a known lecture correctly before it will overwrite the site's copy.

import 'dart:convert';
import 'dart:js_interop';

import 'package:my_lecto/core/services/notes_parser.dart';

@JS('lectoParseNotes')
external set _lectoParseNotes(JSFunction value);

@JS('lectoParserVersion')
external set _lectoParserVersion(JSString value);

/// Bumped by hand when the JSON below changes shape, so the page can refuse
/// to render against a parser older than it expects.
const _shapeVersion = '1';

void main() {
  _lectoParserVersion = _shapeVersion.toJS;
  _lectoParseNotes = ((JSString markdown) {
    final notes = NotesParser.parse(markdown.toDart);
    return jsonEncode(_asJson(notes)).toJS;
  }).toJS;
}

Map<String, dynamic> _asJson(ParsedNotes n) => {
  'isStructured': n.isStructured,
  'summary': n.summary,
  'concepts': n.concepts,
  'tasks': [for (final t in n.tasks) _task(t)],
  'assignments': [for (final a in n.assignments) _task(a)],
  'quizzes': [
    for (final q in n.quizzes)
      {
        'title': q.title,
        'date': q.date?.toIso8601String(),
        'rawDate': q.rawDate,
        'details': q.details,
        'at': q.at?.inSeconds,
      },
  ],
  'important': n.important,
  'examHints': n.examHints,
  'studyGuide': n.studyGuide,
  'deadlines': [
    for (final d in n.deadlines)
      {
        'date': d.date?.toIso8601String(),
        'rawDate': d.rawDate,
        'description': d.description,
      },
  ],
  // Deliberately not sent to the page. A transcript is the one part of a
  // lecture that reads like a recording of a room, and the study site is
  // open to anybody holding a six-character code.
  'hasTranscript': n.hasTranscript,
  'sections': [
    for (final s in n.extraSections) {'title': s.title, 'body': s.body},
  ],
};

Map<String, dynamic> _task(NoteTask t) => {
  'text': t.text,
  'done': t.done,
  'due': t.due?.toIso8601String(),
  'details': t.details,
  'at': t.at?.inSeconds,
};
