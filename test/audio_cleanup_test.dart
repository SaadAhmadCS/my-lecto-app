import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/recording/data/services/audio_cleanup_service.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Getting the phone's space back without losing a lecture.
///
/// The whole safety of this rests on one rule: audio whose notes do not exist
/// yet is the only copy of that lecture, and must never be offered.
void main() {
  sqfliteFfiInit();

  late Database db;
  const service = AudioCleanupService();

  Future<void> lecture(
    String id, {
    required int daysAgo,
    required int bytes,
    String? notes,
  }) async {
    await db.insert('recordings', {
      'id': id,
      'subject_id': 's1',
      'title': 'Lecture $id',
      'created_at': DateTime.now()
          .subtract(Duration(days: daysAgo))
          .toIso8601String(),
      'notes_markdown': notes,
    });
    await db.insert('audio_chunks', {
      'id': 'c-$id',
      'recording_id': id,
      'file_path': '/nowhere/$id.m4a',
      'size_bytes': bytes,
    });
  }

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE recordings (id TEXT PRIMARY KEY, subject_id TEXT NOT NULL,
        title TEXT NOT NULL, created_at TEXT, notes_markdown TEXT)
    ''');
    await db.execute('''
      CREATE TABLE audio_chunks (id TEXT PRIMARY KEY,
        recording_id TEXT NOT NULL, file_path TEXT NOT NULL,
        size_bytes INTEGER NOT NULL DEFAULT 0)
    ''');
    await db.execute('''
      CREATE TABLE subjects (id TEXT PRIMARY KEY, name TEXT NOT NULL)
    ''');
    await db.insert('subjects', {'id': 's1', 'name': 'Linear Algebra'});
    RecordingDatabase.overrideForTesting(db);
  });

  tearDown(() async {
    RecordingDatabase.overrideForTesting(null);
    await db.close();
  });

  test('a lecture with no notes is never offered', () async {
    await lecture('waiting', daysAgo: 30, bytes: 500, notes: null);
    await lecture('blank', daysAgo: 30, bytes: 500, notes: '   ');
    await lecture('done', daysAgo: 30, bytes: 500, notes: '## Summary');

    final offered = await service.freeable();
    expect(
      offered.map((l) => l.id),
      ['done'],
      reason: 'audio with no notes is the only copy of that lecture',
    );
  });

  test('what is still needed is counted separately, not hidden', () async {
    await lecture('waiting', daysAgo: 3, bytes: 1000, notes: null);
    await lecture('done', daysAgo: 3, bytes: 500, notes: '## Summary');

    final needed = await service.stillNeeded();
    expect(needed.lectures, 1);
    expect(needed.bytes, 1000);
  });

  test('freeing keeps the lecture and its notes', () async {
    await lecture('a', daysAgo: 30, bytes: 400, notes: '## Summary\nthe notes');

    await service.free('a');

    final row = (await db.query(
      'recordings',
      where: 'id = ?',
      whereArgs: ['a'],
    )).single;
    expect(row['title'], 'Lecture a', reason: 'the lecture itself stays');
    expect(row['notes_markdown'], contains('the notes'));
    expect(
      await db.query(
        'audio_chunks',
        where: 'recording_id = ?',
        whereArgs: ['a'],
      ),
      isEmpty,
      reason: 'only the audio goes',
    );
  });

  test('the fortnight rule leaves recent lectures alone', () async {
    await lecture('old', daysAgo: 20, bytes: 900, notes: '## Summary');
    await lecture('lastweek', daysAgo: 6, bytes: 900, notes: '## Summary');
    await lecture('today', daysAgo: 0, bytes: 900, notes: '## Summary');

    final done = await service.freeOlderThan();

    expect(done.lectures, 1);
    // This week and last week are the ones somebody might re-send to an AI
    // because the notes came back wrong.
    final left = (await db.query(
      'audio_chunks',
      columns: ['recording_id'],
    )).map((r) => r['recording_id']).toList();
    expect(left, containsAll(['lastweek', 'today']));
    expect(left, isNot(contains('old')));
  });

  test('a file already gone is still reported honestly', () async {
    // The rows exist and the files do not — Android cleared them, or a
    // restore brought the database back without them. Reporting "0 bytes
    // freed" while removing a gigabyte of rows is worse than an estimate.
    await lecture(
      'a',
      daysAgo: 30,
      bytes: 42 * 1024 * 1024,
      notes: '## Summary',
    );

    final freed = await service.free('a');

    expect(freed, 42 * 1024 * 1024);
    expect(await db.query('audio_chunks'), isEmpty);
  });

  group('sizes read the way somebody would say them', () {
    test('rounds sensibly', () {
      expect(AudioCleanupService.size(900), '900 bytes');
      expect(AudioCleanupService.size(2048), '2 KB');
      expect(AudioCleanupService.size(5 * 1024 * 1024), '5 MB');
      expect(AudioCleanupService.size(1610612736), '1.5 GB');
    });
  });
}
