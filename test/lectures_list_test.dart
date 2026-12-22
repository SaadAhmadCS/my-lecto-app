import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/recording/data/local/recording_dao.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:my_lecto/features/recording/data/local/recording_feed.dart';
import 'package:my_lecto/features/transcript/presentation/screens/transcripts_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The list of every lecture, from the real database to the real screen.
///
/// It was read once when it opened. A lecture deleted on its own page stayed
/// on it and opened as an empty page; one that failed to delete left a gap.
void main() {
  sqfliteFfiInit();

  late Database db;
  late Directory files;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    files = await Directory.systemTemp.createTemp('lecto_list_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => files.path,
        );
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await RecordingDatabase.createForTesting(db);
    RecordingDatabase.overrideForTesting(db);
    await db.insert('subjects', {
      'id': 'ml',
      'name': 'Machine Learning',
      'created_at': '2026-01-01',
      'updated_at': '2026-01-01',
    });
  });

  tearDown(() async {
    RecordingDatabase.overrideForTesting(null);
    await db.close();
    if (await files.exists()) await files.delete(recursive: true);
  });

  Future<void> lecture(String id, String title) =>
      RecordingDao().insertRecording(
        id: id,
        subjectId: 'ml',
        title: title,
        status: 'completed',
      );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  Future<void> show(WidgetTester tester, {RecordingDao? dao}) async {
    await tester.binding.setSurfaceSize(const Size(390, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<RecordingDao>(
            create: (_) => dao ?? RecordingDao(),
          ),
          RepositoryProvider<RecordingFeed>(create: (_) => RecordingFeed()),
        ],
        child: const MaterialApp(home: TranscriptsScreen()),
      ),
    );
    await settle(tester);
  }

  testWidgets('a lecture deleted on its own page leaves the list', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await lecture('a', 'Gradient descent');
      await lecture('b', 'Overfitting');
    });
    await show(tester);
    expect(find.text('Gradient descent'), findsOneWidget);

    await tester.runAsync(() => RecordingDao().deleteRecording('a'));
    await settle(tester);

    expect(find.text('Gradient descent'), findsNothing);
    expect(find.text('Overfitting'), findsOneWidget);
  });

  testWidgets('the filter lets go once nothing needs your AI', (tester) async {
    await tester.runAsync(() => lecture('a', 'Gradient descent'));
    await show(tester);

    await tester.tap(find.text('Needs your AI · 1'));
    await settle(tester);
    expect(find.text('Gradient descent'), findsOneWidget);

    // Notes pasted on the lecture's page: nothing is waiting any more.
    await tester.runAsync(
      () => RecordingDao().saveNotes(id: 'a', notesMarkdown: '# Notes'),
    );
    await settle(tester);

    expect(
      find.text('Gradient descent'),
      findsOneWidget,
      reason: 'a blank list with no chip left to undo the filter',
    );
  });

  testWidgets('a delete that fails keeps the lecture on the list', (
    tester,
  ) async {
    await tester.runAsync(() => lecture('a', 'Gradient descent'));
    await show(tester, dao: _LockedDao());

    await tester.drag(find.text('Gradient descent'), const Offset(-500, 0));
    await settle(tester);
    await tester.tap(find.text('Delete'));
    await settle(tester);

    expect(find.text('Gradient descent'), findsOneWidget);
    expect(find.textContaining('delete the recording'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a delete that works takes it off the list', (tester) async {
    await tester.runAsync(() async {
      await lecture('a', 'Gradient descent');
      await lecture('b', 'Overfitting');
    });
    await show(tester);

    await tester.drag(find.text('Gradient descent'), const Offset(-500, 0));
    await settle(tester);
    await tester.tap(find.text('Delete'));
    await settle(tester);

    expect(find.text('Gradient descent'), findsNothing);
    expect(find.text('Recording deleted'), findsOneWidget);
    final left = await tester.runAsync(() => db.query('recordings'));
    expect(left!.map((r) => r['id']), ['b']);
  });
}

/// A database that will not let go of anything.
class _LockedDao extends RecordingDao {
  @override
  Future<void> deleteRecording(String id) async =>
      throw StateError('database is locked');
}
