import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/core/permissions/permission_service.dart';
import 'package:my_lecto/features/recording/data/local/recording_dao.dart';
import 'package:my_lecto/features/recording/data/local/recording_database.dart';
import 'package:my_lecto/features/recording/data/services/audio_recorder_service.dart';
import 'package:my_lecto/features/recording/data/services/photo_capture_service.dart';
import 'package:my_lecto/features/recording/data/services/storage_monitor_service.dart';
import 'package:my_lecto/features/recording/presentation/bloc/recording_bloc.dart';
import 'package:my_lecto/features/recording/presentation/bloc/recording_event.dart';
import 'package:my_lecto/features/recording/presentation/bloc/recording_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_microphone.dart';

class _Permissions extends PermissionService {
  bool granted = true;

  @override
  Future<bool> requestMicrophone() async => granted;
}

/// Recording from the button to the list of lectures: what is written down,
/// when, and what a student is told when it goes wrong.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Database db;
  late Directory root;
  late FakeMicrophone mic;
  late _Permissions permissions;
  late int freeBytes;
  late AudioRecorderService recorder;
  late RecordingBloc bloc;
  var ids = 0;

  Future<T> next<T extends RecordingBlocState>() => bloc.stream
      .firstWhere((s) => s is T)
      .then((s) => s as T)
      .timeout(const Duration(seconds: 5));

  Future<List<Map<String, Object?>>> recordings() => db.query('recordings');

  Future<void> waitFor(bool Function() done) async {
    final until = DateTime.now().add(const Duration(seconds: 5));
    while (!done()) {
      if (DateTime.now().isAfter(until)) fail('Waited too long');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  setUp(() async {
    ids = 0;
    SharedPreferences.setMockInitialValues({});
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await RecordingDatabase.createForTesting(db);
    RecordingDatabase.overrideForTesting(db);
    root = await Directory.systemTemp.createTemp('lecto_bloc_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async => root.path);

    mic = FakeMicrophone();
    permissions = _Permissions();
    freeBytes = 10 * 1024 * 1024 * 1024;
    recorder = AudioRecorderService(
      storageMonitor: StorageMonitorService(freeBytes: () async => freeBytes),
      microphone: mic,
      keepAlive: FakeKeepAlive(),
      recordingDir: (id) async => Directory('${root.path}/recordings/$id'),
      onScreen: () => true,
      timings: const RecorderTimings(
        tick: Duration(milliseconds: 20),
        meter: Duration(milliseconds: 10),
        firstSound: Duration(milliseconds: 300),
        quiet: Duration(milliseconds: 150),
        roomEvery: 1,
        retryWaits: [Duration(milliseconds: 30)],
      ),
    );
    bloc = RecordingBloc(
      recorderService: recorder,
      storageMonitor: StorageMonitorService(freeBytes: () async => freeBytes),
      photoService: PhotoCaptureService(),
      permissionService: permissions,
      recordingDao: RecordingDao(),
      newId: () => 'rec-${++ids}',
    );
  });

  tearDown(() async {
    await recorder.stopRecording();
    await bloc.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    RecordingDatabase.overrideForTesting(null);
    await db.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('a recording is written down before its first second', () async {
    // So one cut off by a dead phone is found again at the next start.
    bloc.add(
      const StartRecordingEvent(subjectId: 'unsorted', title: 'Algebra'),
    );
    await next<RecordingInProgress>();

    final rows = await recordings();
    expect(rows.single['status'], 'recording');
    expect(rows.single['title'], 'Algebra');
  });

  test('a second start while recording is ignored', () async {
    bloc
      ..add(const StartRecordingEvent(subjectId: 'unsorted'))
      ..add(const StartRecordingEvent(subjectId: 'unsorted'));
    await next<RecordingInProgress>();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(await recordings(), hasLength(1));
    expect(recorder.currentRecordingId, 'rec-1');
  });

  test('a start that fails leaves no empty lecture, and says why', () async {
    mic.deaf = true;

    bloc.add(const StartRecordingEvent(subjectId: 'unsorted'));
    final error = await next<RecordingError>();

    expect(error.message, contains('microphone did not start'));
    expect(await recordings(), isEmpty);
    expect(bloc.isActive, isFalse);
  });

  test('without the microphone allowed, it points to the settings', () async {
    permissions.granted = false;

    bloc.add(const StartRecordingEvent(subjectId: 'unsorted'));
    final error = await next<RecordingError>();

    expect(error.fixInSettings, isTrue);
    expect(await recordings(), isEmpty);
  });

  test('stopping saves the lecture and every part of it', () async {
    bloc.add(const StartRecordingEvent(subjectId: 'unsorted'));
    await next<RecordingInProgress>();
    await Future<void>.delayed(const Duration(milliseconds: 150));

    final saving = next<RecordingSaving>();
    final done = next<RecordingCompleted>();
    bloc.add(const StopRecordingEvent());
    await saving;
    final completed = await done;

    expect(completed.listed, isTrue);
    expect(completed.stopReason, isNull);
    final row = (await recordings()).single;
    expect(row['status'], 'completed');
    expect(row['total_duration_ms'], completed.totalDuration.inMilliseconds);
    expect(row['total_duration_ms'], greaterThan(0));
    final chunks = await db.query('audio_chunks');
    expect(chunks, hasLength(completed.totalChunks));
    expect(await File(chunks.single['file_path'] as String).exists(), isTrue);
  });

  test('Stop pressed twice saves once', () async {
    bloc.add(const StartRecordingEvent(subjectId: 'unsorted'));
    await next<RecordingInProgress>();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final completions = <RecordingCompleted>[];
    final sub = bloc.stream.listen((s) {
      if (s is RecordingCompleted) completions.add(s);
    });
    bloc
      ..add(const StopRecordingEvent())
      ..add(const StopRecordingEvent());
    await next<RecordingCompleted>();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await sub.cancel();

    expect(completions, hasLength(1));
  });

  test('a phone running out of room stops and saves it, and says so', () async {
    bloc.add(const StartRecordingEvent(subjectId: 'unsorted'));
    await next<RecordingInProgress>();
    await Future<void>.delayed(const Duration(milliseconds: 60));

    freeBytes = 5 * 1024 * 1024;
    final completed = await next<RecordingCompleted>();

    expect(completed.stopReason, StopReason.storageFull);
    expect((await recordings()).single['status'], 'completed');
  });

  test('a microphone taken away shows on screen', () async {
    bloc.add(const StartRecordingEvent(subjectId: 'unsorted'));
    await next<RecordingInProgress>();

    mic.takeAway();
    await waitFor(
      () =>
          bloc.state is RecordingInProgress &&
          (bloc.state as RecordingInProgress).trouble == MicTrouble.lost,
    );

    mic.giveBack();
    await waitFor(
      () =>
          bloc.state is RecordingInProgress &&
          (bloc.state as RecordingInProgress).trouble == MicTrouble.none,
    );
  });

  test('a photo taken while paused belongs to the lecture', () async {
    bloc.add(const StartRecordingEvent(subjectId: 'unsorted'));
    await next<RecordingInProgress>();
    bloc.add(const PauseRecordingEvent());
    await next<RecordingPaused>();

    final shot = File('${root.path}/cache/camera.jpg');
    await shot.create(recursive: true);
    await shot.writeAsString('jpeg');
    bloc.add(CapturePhotoEvent(photoFilePath: shot.path));
    final paused = await bloc.stream
        .firstWhere((s) => s is RecordingPaused && s.photos.isNotEmpty)
        .timeout(const Duration(seconds: 5));

    expect((paused as RecordingPaused).photos, hasLength(1));
    expect(await db.query('photos'), hasLength(1));
    // The camera's own copy is not left behind in the cache.
    expect(await shot.exists(), isFalse);
  });

  test('a photo that arrives just after Stop still belongs to it', () async {
    bloc.add(const StartRecordingEvent(subjectId: 'unsorted'));
    await next<RecordingInProgress>();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    bloc.add(const StopRecordingEvent());
    await next<RecordingCompleted>();

    final shot = File('${root.path}/cache/late.jpg');
    await shot.create(recursive: true);
    await shot.writeAsString('jpeg');
    bloc.add(CapturePhotoEvent(photoFilePath: shot.path));
    await waitFor(() => !shot.existsSync());

    final photos = await db.query('photos');
    expect(photos.single['recording_id'], 'rec-1');
  });
}
