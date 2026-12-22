import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/services/notes_parser.dart';
import 'package:my_lecto/core/services/pdf_export_service.dart';

/// The PDF a student downloads to study from, or prints before an exam.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String bullets(String what, int n) => [
    for (var i = 1; i <= n; i++)
      '- $what $i: the eigenvectors of a symmetric matrix are orthogonal, '
          'which is why the spectral theorem lets us diagonalise it.',
  ].join('\n');

  // Every section long enough that no one of them fits on one A4 page.
  final long =
      '''
## Summary
${List.filled(40, 'Today we went through eigenvalues and what they mean for a matrix that is applied again and again.').join(' ')}

## Important
${bullets('Remember', 120)}

## Key Concepts
${bullets('Concept', 120)}

## Exam Hints
${bullets('Hint', 120)}

## Tasks
${bullets('Task', 80)}

## Quizzes & Exams
${bullets('Quiz', 60)}
''';

  test('the notes really are read as long sections', () {
    final notes = NotesParser.parse(long);
    expect(notes.isStructured, isTrue);
    expect(notes.important, hasLength(120));
    expect(notes.examHints, hasLength(120));
  });

  test('a long lecture still makes a PDF', () async {
    final bytes = await PdfExportService.generatePdf(
      title: 'Linear Algebra, a long one',
      subjectName: 'Linear Algebra',
      recordingDate: DateTime(2026, 12, 22),
      duration: const Duration(hours: 2),
      summaryMarkdown: long,
    );
    expect(bytes.length, greaterThan(10000));
  });

  test('notes the AI did not put under headings still make a PDF', () async {
    final bytes = await PdfExportService.generatePdf(
      title: 'Plain',
      summaryMarkdown: List.filled(400, 'A line of plain notes.').join('\n\n'),
    );
    expect(bytes, isNotEmpty);
  });

  // A paragraph taller than a page fit on no page, and the export gave up.
  final wall = List.filled(
    1500,
    'Today we went through eigenvalues and what they mean.',
  ).join(' ');

  test('a transcript written as one paragraph still makes a PDF', () async {
    final bytes = await PdfExportService.generatePdf(
      title: 't',
      summaryMarkdown: '## Key Concepts\n- a\n',
      transcriptMarkdown: wall,
      includeTranscript: true,
    );
    expect(bytes, isNotEmpty);
  });

  test('one enormous bullet or quote still makes a PDF', () async {
    for (final notes in ['## Key Concepts\n- $wall\n', '> $wall\n', wall]) {
      expect(
        await PdfExportService.generatePdf(title: 't', summaryMarkdown: notes),
        isNotEmpty,
      );
    }
  });

  test('cutting a paragraph into pieces loses no word', () {
    final text = 'The **spectral theorem** matters. ${wall} Last line.';
    final parts = PdfExportService.pieces(text);
    expect(parts.length, greaterThan(1));
    String words(String s) =>
        s.replaceAll('**', '').split(RegExp(r'\s+')).join(' ');
    expect(words(parts.join(' ')), words(text));
    for (final part in parts) {
      expect('**'.allMatches(part).length.isEven, isTrue);
    }
    expect(PdfExportService.pieces('Short.'), ['Short.']);
  });

  group('the file name', () {
    test('keeps nothing a phone cannot save', () {
      // Every lecture is called "Recording 22/12 5:27" until it is renamed;
      // the slash made a folder of it and the save failed.
      final name = PdfExportService.generateFilename(
        subjectName: 'C/C++ Lab: Section A',
        date: DateTime(2026, 12, 22),
        title: 'Recording 22/12 5:27 "draft"? <x>|*\\',
      );
      expect(name, endsWith('.pdf'));
      expect(name, isNot(matches(RegExp(r'[\\/:*?"<>|]'))));
      expect(name, contains('2026-12-22'));
      expect(name, contains('Recording'));
    });

    test('keeps a name in Urdu', () {
      final name = PdfExportService.generateFilename(title: 'لکچر ایک');
      expect(name, contains('لکچر'));
    });

    test('is never too long to save', () {
      final name = PdfExportService.generateFilename(
        subjectName: 'S' * 200,
        title: 'T' * 300,
      );
      expect(name.length, lessThanOrEqualTo(120));
      expect(name, endsWith('.pdf'));
    });
  });
}
