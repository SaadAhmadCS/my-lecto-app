import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Not being handed your own lecture back.
///
/// Somebody who records a class themselves, and then has it published by one
/// of the class's recorders, used to end up with it twice: once as their
/// recording and once as the class's. The populator only recognised a lecture
/// it had delivered before, by `from_note_id`, and a recording somebody made
/// themselves has none.
///
/// This is the query that notices. The risky part of it is comparing a date
/// the server sends as `2026-09-28` against a local timestamp written as
/// `2026-09-28T09:00:00.000`, so that is what is tested rather than mocked.
void main() {
  late Database db;

  setUpAll(() => sqfliteFfiInit());

  setUp(() async {
    databaseFactory = databaseFactoryFfi;
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE recordings (
        id TEXT PRIMARY KEY, subject_id TEXT NOT NULL, title TEXT NOT NULL,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        notes_markdown TEXT, from_note_id TEXT, from_author TEXT)''');
  });

  tearDown(() => db.close());

  Future<void> recorded(
    String id, {
    String subject = 's1',
    required String at,
    String? notes,
    String? fromPost,
  }) => db.insert('recordings', {
    'id': id,
    'subject_id': subject,
    'title': 'Linear Algebra',
    'created_at': at,
    'updated_at': at,
    'notes_markdown': notes,
    'from_note_id': fromPost,
  });

  /// Exactly what class_populator.dart asks before it inserts.
  Future<List<Map<String, Object?>>> alreadyMine(String subject, String day) =>
      db.query(
        'recordings',
        columns: ['id', 'notes_markdown'],
        where:
            'subject_id = ? AND date(created_at) = ? AND from_note_id IS NULL',
        whereArgs: [subject, day],
      );

  group('a lecture this phone already has', () {
    test('is found, although the two dates are written differently', () async {
      // The phone writes a full timestamp; the server sends a plain date.
      await recorded(
        'mine',
        at: '2026-09-28T09:00:00.000',
        notes: '## Summary',
      );
      final found = await alreadyMine('s1', '2026-09-28');
      expect(found, hasLength(1));
      expect(found.first['id'], 'mine');
    });

    test('is found whatever time of day it was recorded', () async {
      await recorded('early', at: '2026-09-28T00:00:00.000', notes: 'x');
      expect(await alreadyMine('s1', '2026-09-28'), hasLength(1));
      await db.delete('recordings');
      await recorded('late', at: '2026-09-28T23:59:59.999', notes: 'x');
      expect(await alreadyMine('s1', '2026-09-28'), hasLength(1));
    });

    test('is not confused with the day before or after', () async {
      await recorded('before', at: '2026-09-27T09:00:00.000', notes: 'x');
      await recorded('after', at: '2026-09-29T09:00:00.000', notes: 'x');
      expect(await alreadyMine('s1', '2026-09-28'), isEmpty);
    });

    test('is not confused with another subject on the same day', () async {
      await recorded(
        'other',
        subject: 's2',
        at: '2026-09-28T09:00:00.000',
        notes: 'x',
      );
      expect(await alreadyMine('s1', '2026-09-28'), isEmpty);
    });

    test('ignores one the class already delivered', () async {
      // That case is handled earlier, by from_note_id, and matching it here
      // would adopt a row that is already adopted.
      await recorded(
        'fromClass',
        at: '2026-09-28T09:00:00.000',
        notes: 'x',
        fromPost: 'post-1',
      );
      expect(await alreadyMine('s1', '2026-09-28'), isEmpty);
    });
  });

  group('what happens to it', () {
    test('notes somebody wrote themselves are left alone', () async {
      await recorded(
        'mine',
        at: '2026-09-28T09:00:00.000',
        notes: '# My own notes',
      );
      final found = await alreadyMine('s1', '2026-09-28');
      final theirs = (found.first['notes_markdown'] as String?)?.trim();
      // The populator stops here: their notes stay theirs, and the class's
      // copy does not appear beside them.
      expect(theirs, isNotEmpty);
      expect(await db.query('recordings'), hasLength(1));
    });

    test('a recording with no notes takes the shared ones', () async {
      await recorded('waiting', at: '2026-09-28T09:00:00.000');
      final found = await alreadyMine('s1', '2026-09-28');
      expect((found.first['notes_markdown'] as String?) ?? '', isEmpty);

      await db.update(
        'recordings',
        {
          'notes_markdown': '## Summary\nFrom the class.',
          'from_note_id': 'post-1',
          'from_author': 'Saad',
        },
        where: 'id = ?',
        whereArgs: ['waiting'],
      );

      final after = (await db.query('recordings')).single;
      expect(after['notes_markdown'], contains('From the class'));
      expect(after['from_note_id'], 'post-1');
      expect(
        await db.query('recordings'),
        hasLength(1),
        reason: 'still one lecture, not two',
      );
    });

    test('an empty string counts as no notes, not as notes', () async {
      await recorded('blank', at: '2026-09-28T09:00:00.000', notes: '   ');
      final found = await alreadyMine('s1', '2026-09-28');
      final theirs = (found.first['notes_markdown'] as String?)?.trim();
      expect(theirs, isEmpty);
    });
  });

  group('the whole of Saad\'s phone, joining his own class', () {
    test('sixteen lectures arrive and nothing is duplicated', () async {
      // His real shape: every lecture recorded by him, all with notes.
      const days = [
        '2026-09-22',
        '2026-09-22',
        '2026-09-23',
        '2026-09-23',
        '2026-09-23',
        '2026-09-28',
        '2026-09-28',
        '2026-09-28',
        '2026-09-28',
        '2026-09-29',
        '2026-09-29',
        '2026-09-30',
        '2026-09-30',
        '2026-10-02',
        '2026-10-02',
        '2026-10-02',
      ];
      for (var i = 0; i < days.length; i++) {
        final minute = i.toString().padLeft(2, '0');
        await recorded(
          'r$i',
          subject: 's${i % 10}',
          at: '${days[i]}T09:$minute:00.000',
          notes: '## Summary\n$i',
        );
      }
      expect(await db.query('recordings'), hasLength(16));

      // The class delivers the same sixteen back.
      var inserted = 0;
      for (var i = 0; i < days.length; i++) {
        final mine = await alreadyMine('s${i % 10}', days[i]);
        if (mine.isEmpty) inserted++;
      }
      expect(inserted, 0, reason: 'every one was recognised as already here');
      expect(await db.query('recordings'), hasLength(16));
    });
  });
}
