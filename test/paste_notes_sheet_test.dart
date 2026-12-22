import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/services/notes_parser.dart';
import 'package:my_lecto/features/recording/presentation/widgets/paste_notes_sheet.dart';

void main() {
  const structured = '''
Summary
A lecture about databases.
Key Concepts
 * SQL — a query language.
Tasks
 * [ ] Read chapter 4
Deadlines
 * 2026-10-01 — Quiz
''';

  /// Pumps a button that opens the sheet, and records what it returned.
  Future<List<PasteChoice?>> openSheet(
    WidgetTester tester, {
    required String markdown,
    bool hasNotes = false,
    bool suggestAdding = false,
  }) async {
    final results = <PasteChoice?>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                results.add(
                  await PasteNotesSheet.show(
                    context,
                    notes: NotesParser.parse(markdown),
                    markdownStyle: MarkdownStyleSheet(),
                    hasNotes: hasNotes,
                    suggestAdding: suggestAdding,
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return results;
  }

  testWidgets('shows what was found before saving', (tester) async {
    await openSheet(tester, markdown: structured);

    expect(find.text('Review notes'), findsOneWidget);
    // The count line is what makes a bad paste obvious at a glance.
    expect(
      find.textContaining('1 concept'),
      findsOneWidget,
      reason: 'should report what the parser found',
    );
    expect(find.textContaining('1 task'), findsOneWidget);
    expect(find.textContaining('1 other date'), findsOneWidget);
    // Rendered with the same widget the Notes tab uses.
    expect(find.text('Read chapter 4'), findsOneWidget);
  });

  testWidgets('counts read naturally for one and for many', (tester) async {
    await openSheet(
      tester,
      markdown: '''
Tasks
 * [ ] One
 * [ ] Two
Deadlines
 * 2026-10-01 — Quiz
''',
    );

    expect(find.textContaining('2 tasks'), findsOneWidget);
    expect(find.textContaining('1 other date ·'), findsNothing);
    expect(find.textContaining('1 other date'), findsOneWidget);
  });

  testWidgets('Save notes confirms', (tester) async {
    final results = await openSheet(tester, markdown: structured);

    await tester.tap(find.text('Save notes'));
    await tester.pumpAndSettle();

    expect(results, [PasteChoice.save]);
  });

  testWidgets('Discard does not confirm', (tester) async {
    final results = await openSheet(tester, markdown: structured);

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();

    expect(results, [null]);
  });

  testWidgets('dismissing without choosing does not confirm', (tester) async {
    // Tapping the scrim must not be read as approval.
    final results = await openSheet(tester, markdown: structured);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(results, [null]);
  });

  testWidgets('warns when the paste is not notes', (tester) async {
    await openSheet(tester, markdown: 'https://example.com/some-link-i-copied');

    expect(
      find.textContaining('does not look like lecture notes'),
      findsOneWidget,
    );
  });

  group('when there are notes already', () {
    // The app used to decide this from what had been pasted since the screen
    // was opened. Android closes it while the AI app is busy, so the second
    // half of a long lecture came back and replaced the first.
    testWidgets('asks whether to add to them or replace them', (tester) async {
      await openSheet(tester, markdown: structured, hasNotes: true);

      expect(find.textContaining('has notes already'), findsOneWidget);
      expect(find.text('Add to the notes'), findsOneWidget);
      expect(find.text('Replace the notes'), findsOneWidget);
      expect(find.text('Save notes'), findsNothing);
    });

    for (final (label, choice) in [
      ('Add to the notes', PasteChoice.add),
      ('Replace the notes', PasteChoice.replace),
      ('Discard', null),
    ]) {
      testWidgets('"$label" says so', (tester) async {
        final results = await openSheet(
          tester,
          markdown: structured,
          hasNotes: true,
          suggestAdding: true,
        );
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(results, [choice]);
      });
    }

    testWidgets('the likelier one is the button that stands out', (
      tester,
    ) async {
      await openSheet(
        tester,
        markdown: structured,
        hasNotes: true,
        suggestAdding: true,
      );
      expect(
        find.widgetWithText(FilledButton, 'Add to the notes'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(OutlinedButton, 'Replace the notes'),
        findsOneWidget,
      );
    });

    testWidgets('a first paste is not asked about', (tester) async {
      await openSheet(tester, markdown: structured);
      expect(find.textContaining('has notes already'), findsNothing);
      expect(find.text('Add to the notes'), findsNothing);
    });
  });

  testWidgets('tasks are not tickable before saving', (tester) async {
    // Ticking a box in the preview would be lost when the markdown is stored.
    await openSheet(tester, markdown: structured);

    final tile = tester.widget<InkWell>(
      find.ancestor(
        of: find.text('Read chapter 4'),
        matching: find.byType(InkWell),
      ),
    );
    expect(tile.onTap, isNull);
  });
}
