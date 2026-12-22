import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/recording/data/local/recording_dao.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:my_lecto/features/recording/data/services/audio_files.dart';
import 'package:my_lecto/features/recording/data/services/recording_recovery_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_microphone.dart';

/// What the next start does with a lecture whose recording was cut off.
///
/// The sound is on the phone within a second of being spoken, so there is
/// nearly always something to finish, and none of it may be thrown away.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  const audio = MethodChannel('com.lecto.lecto/audio');
  late Database db;
  late Directory root;
  final dao = RecordingDao();
  late RecordingRecoveryService recovery;

  Directory folder(String id) => Directory('${root.path}/$id');

  /// [frames] frames of sound, about 46 ms each.
  Future<File> raw(String id, int index, {int frames = 100}) async {
    final file = File('${folder(id).path}/${AudioFiles.rawName(index)}');
    await file.create(recursive: true);
    await file.writeAsBytes([for (var i = 0; i < frames; i++) ...adtsFrame()]);
    return file;
  }

  Future<File> m4a(String id, int index, {String body = 'm4a'}) async {
    final file = File(
      '${folder(id).path}/chunk_${index.toString().padLeft(3, '0')}.m4a',
    );
    await file.create(recursive: true);
    await file.writeAsString(body);
    return file;
  }

  Future<void> cutOff(String id, {String title = 'Algebra'}) =>
      dao.insertRecording(id: id, subjectId: 'unsorted', title: title);

  Future<Map<String, Object?>?> row(String id) async {
    final rows = await db.query('recordings', where: 'id = ?', whereArgs: [id]);
    return rows.firstOrNull;
  }

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await RecordingDatabase.createForTesting(db);
    RecordingDatabase.overrideForTesting(db);
    root = await Directory.systemTemp.createTemp('lecto_recovery_test');
    recovery = RecordingRecoveryService(
      dao: dao,
      recordingsRoot: () async => root,
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audio, null);
    RecordingDatabase.overrideForTesting(null);
    await db.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('the part being recorded when it was cut off is kept', () async {
    await cutOff('rec-1');
    final first = await m4a('rec-1', 0);
    await dao.insertChunk(
      id: 'c0',
      recordingId: 'rec-1',
      sequenceNumber: 0,
      filePath: first.path,
      durationMs: 900000,
      sizeBytes: 3,
    );
    final cut = await raw('rec-1', 1, frames: 1292); // a minute

    final recovered = await recovery.recoverInterrupted();

    expect(recovered.single.recordingId, 'rec-1');
    expect(recovered.single.duration.inSeconds, 900 + 60);
    expect((await row('rec-1'))!['status'], 'completed');
    final chunks = await dao.getChunks('rec-1');
    expect(chunks.map((c) => p.normalize(c['file_path'] as String)), [
      p.normalize(first.path),
      p.normalize(cut.path),
    ]);
    expect(await cut.exists(), isTrue);
  });

  test('a copy half made when the app was ended is removed', () async {
    await cutOff('rec-1');
    final cut = await raw('rec-1', 0);
    final half = File('${folder('rec-1').path}/chunk_000.m4a.part');
    await half.writeAsString('half');

    await recovery.recoverInterrupted();

    expect(await half.exists(), isFalse);
    expect(await cut.exists(), isTrue);
    expect(await dao.getChunks('rec-1'), hasLength(1));
  });

  test('ended after the copy was made: the copy is used', () async {
    await cutOff('rec-1');
    final cut = await raw('rec-1', 0, frames: 1292);
    final copy = await m4a('rec-1', 0);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audio, (call) async {
          if (call.method == 'lengthOf') return 59000;
          return null;
        });

    await recovery.recoverInterrupted();

    final chunks = await dao.getChunks('rec-1');
    expect(p.equals(chunks.single['file_path'] as String, copy.path), isTrue);
    expect(await cut.exists(), isFalse);
  });

  test('a recording cut off before any sound is removed', () async {
    await cutOff('rec-1');
    await raw('rec-1', 0, frames: 0);

    final recovered = await recovery.recoverInterrupted();

    expect(recovered, isEmpty);
    expect(await row('rec-1'), isNull);
    expect(await folder('rec-1').exists(), isFalse);
  });

  test('a recording with photos but no sound keeps its photos', () async {
    await cutOff('rec-1');
    final photo = File('${folder('rec-1').path}/photos/board.jpg');
    await photo.create(recursive: true);
    await photo.writeAsString('jpeg');
    await dao.insertPhoto(
      id: 'p1',
      recordingId: 'rec-1',
      chunkIndex: 0,
      filePath: photo.path,
      timestampMs: 0,
      sizeBytes: 4,
    );

    await recovery.recoverInterrupted();

    expect((await row('rec-1'))!['status'], 'completed');
    expect(await photo.exists(), isTrue);
  });

  test('audio no lecture is listed for is put in the list', () async {
    // The phone could not write the lecture down when it started.
    final cut = await raw('lost-1', 0);

    final recovered = await recovery.recoverInterrupted();

    expect(recovered.single.recordingId, 'lost-1');
    final adopted = await row('lost-1');
    expect(adopted!['subject_id'], RecordingDatabase.unsortedSubjectId);
    expect(adopted['title'], startsWith('Recovered recording'));
    expect(adopted['status'], 'completed');
    final listed = (await dao.getChunks('lost-1')).single['file_path'];
    expect(p.equals(listed as String, cut.path), isTrue);
  });

  test('a folder without audio is not made into a lecture', () async {
    final photo = File('${folder('odd-1').path}/photos/board.jpg');
    await photo.create(recursive: true);
    await photo.writeAsString('jpeg');
    await Directory('${root.path}/empty-1').create();

    final recovered = await recovery.recoverInterrupted();

    expect(recovered, isEmpty);
    expect(await photo.exists(), isTrue, reason: 'never deleted unasked');
    expect(await Directory('${root.path}/empty-1').exists(), isFalse);
  });

  test('what was being deleted is finished off, never brought back', () async {
    final binned = File(
      '${root.path}/${RecordingRecoveryService.trash}/rec-9-1/chunk_000.aac',
    );
    await binned.create(recursive: true);
    await binned.writeAsBytes(adtsFrame());

    final recovered = await recovery.recoverInterrupted();

    expect(recovered, isEmpty);
    expect(await binned.exists(), isFalse);
    expect(await row('rec-9-1'), isNull);
  });

  test('the recording under way right now is left alone', () async {
    await cutOff('rec-1');
    await raw('rec-1', 0);

    final recovered = await recovery.recoverInterrupted(activeId: 'rec-1');

    expect(recovered, isEmpty);
    expect((await row('rec-1'))!['status'], 'recording');
  });

  test('an unfinished .m4a from an older version is removed', () async {
    // Before Lecto saved as it recorded, a part was an .m4a that only played
    // once closed. One cut off can never be played by anything.
    await cutOff('rec-1');
    final broken = await m4a('rec-1', 0);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audio, (call) async => null);

    await recovery.recoverInterrupted();

    expect(await broken.exists(), isFalse);
  });

  test(
    'a part the phone could not measure is kept, and so is the lecture',
    () async {
      await cutOff('rec-1');
      final unknown = await m4a('rec-1', 0);

      await recovery.recoverInterrupted();

      expect(await unknown.exists(), isTrue);
      expect((await row('rec-1'))!['status'], 'completed');
      expect(await dao.getChunks('rec-1'), hasLength(1));
    },
  );
}
