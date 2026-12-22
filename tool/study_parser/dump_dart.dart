// Parses a markdown file with the app's own parser and prints the same JSON
// the compiled JavaScript produces. The build script runs both over the same
// lecture and refuses to ship if they disagree.

import 'dart:convert';
import 'dart:io';

import 'package:my_lecto/core/services/notes_parser.dart';

void main(List<String> args) {
  final notes = NotesParser.parse(File(args.first).readAsStringSync());
  stdout.write(jsonEncode(_asJson(notes)));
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
