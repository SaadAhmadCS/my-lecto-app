import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_lecto/features/recording/data/services/audio_files.dart';
import 'package:my_lecto/features/recording/data/services/audio_recorder_service.dart';
import 'package:my_lecto/features/recording/data/services/storage_monitor_service.dart';

import 'support/fake_microphone.dart';

/// The recorder, against a microphone that misbehaves on purpose.
///
/// Each of these used to cost a student a lecture: a phone call, another app
/// taking the microphone, a microphone that said it started and did not, the
/// phone filling up. Times are shortened so the whole file runs in seconds;
/// the sound itself arrives about nine times faster than speech.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late FakeMicrophone mic;
  late FakeKeepAlive keepAlive;
  late int freeBytes;
  late AudioRecorderService recorder;
  late List<RecorderNews> news;
  late StreamSubscription<RecorderNews> listening;

  const timings = RecorderTimings(
    tick: Duration(milliseconds: 20),
    meter: Duration(milliseconds: 10),
    firstSound: Duration(milliseconds: 300),
    quiet: Duration(milliseconds: 150),
    silentFor: Duration(milliseconds: 100),
    surelyEvery: 5,
    roomEvery: 1,
    noticeEvery: 1000,
    retryWaits: [Duration(milliseconds: 30)],
  );

  Directory folder(String id) => Directory('${root.path}/$id');

  AudioRecorderService build() => AudioRecorderService(
    storageMonitor: StorageMonitorService(freeBytes: () async => freeBytes),
    microphone: mic,
    keepAlive: keepAlive,
    recordingDir: (id) async => folder(id),
    onScreen: () => true,
    timings: timings,
  );

  Future<void> waitFor(
    bool Function() done, {
    Duration within = const Duration(seconds: 5),
  }) async {
    final until = DateTime.now().add(within);
    while (!done()) {
      if (DateTime.now().isAfter(until)) fail('Waited too long');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lecto_recorder_test');
    mic = FakeMicrophone();
    keepAlive = FakeKeepAlive();
    freeBytes = 10 * 1024 * 1024 * 1024;
    recorder = build();
    news = [];
    listening = recorder.news.listen(news.add);
  });

  tearDown(() async {
    await recorder.stopRecording();
    await listening.cancel();
    if (await root.exists()) await root.delete(recursive: true);
  });

  group('starting', () {
    test('counts as started only once sound arrives', () async {
      await recorder.startRecording('rec-1', title: 'Algebra');

      expect(recorder.isRecording, isTrue);
      expect(mic.framesSent, greaterThan(0));
      expect(keepAlive.said.first, 'start');
    });

    test('a microphone that never sends sound is not a recording', () async {
      // The phone says "recording" even when it could not start. The old
      // recorder believed it, and ran a timer for an hour over an empty file.
      mic.deaf = true;

      await expectLater(
        recorder.startRecording('rec-1'),
        throwsA(isA<RecorderException>()),
      );
      expect(recorder.isRecording, isFalse);
      expect(mic.isOpen, isFalse);
      expect(keepAlive.said.last, 'stop');
      expect(await folder('rec-1').exists(), isFalse);
    });

    test('tries a second time before giving up', () async {
      // A microphone just let go by another app is sometimes not ready.
      mic.deafOpens = 1;

      await recorder.startRecording('rec-1');

      expect(recorder.isRecording, isTrue);
      expect(mic.opens, 2);
    });

    test('without permission it says where to allow it', () async {
      mic.permitted = false;

      await expectLater(
        recorder.startRecording('rec-1'),
        throwsA(
          isA<RecorderException>().having(
            (e) => e.permission,
            'permission',
            true,
          ),
        ),
      );
      expect(mic.opens, 0);
      expect(keepAlive.said, isEmpty);
    });

    test('a full phone is refused before anything starts', () async {
      freeBytes = 10 * 1024 * 1024;

      await expectLater(
        recorder.startRecording('rec-1'),
        throwsA(
          isA<RecorderException>().having(
            (e) => e.message,
            'message',
            contains('Not enough space'),
          ),
        ),
      );
      expect(mic.opens, 0);
    });

    test(
      'a phone that cannot say how much room it has still records',
      () async {
        final unsure = AudioRecorderService(
          storageMonitor: StorageMonitorService(freeBytes: () async => null),
          microphone: mic,
          keepAlive: keepAlive,
          recordingDir: (id) async => folder(id),
          timings: timings,
        );

        await unsure.startRecording('rec-1');

        expect(unsure.isRecording, isTrue);
        await unsure.stopRecording();
      },
    );

    test('a second start while recording is refused', () async {
      await recorder.startRecording('rec-1');

      await expectLater(recorder.startRecording('rec-2'), throwsStateError);
      expect(recorder.currentRecordingId, 'rec-1');
    });
  });

  group('while recording', () {
    test('sound is on the phone within a second of being heard', () async {
      // What makes being ended by Android cost a second rather than a part.
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final raw = File('${folder('rec-1').path}/${AudioFiles.rawName(0)}');
      expect(await raw.exists(), isTrue);
      expect(await AudioFiles.lengthOfRaw(raw), greaterThan(Duration.zero));
    });

    test('the time shown is the sound recorded, not a clock', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final heard = Duration(
        microseconds: mic.framesSent * 1024 * 1000000 ~/ 22050,
      );
      final shown = recorder.totalDuration;
      expect(
        (heard - shown).abs(),
        lessThan(const Duration(milliseconds: 200)),
      );
    });

    test('a microphone taken by another app is asked for back', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 60));

      mic.takeAway();
      await waitFor(
        () => news.whereType<TroubleNews>().any(
          (n) => n.trouble == MicTrouble.lost,
        ),
      );
      expect(keepAlive.lastTrouble, MicTrouble.lost);

      // The time stops while nothing is heard.
      final stopped = recorder.totalDuration;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(recorder.totalDuration, stopped);

      mic.giveBack();
      // Waits for the all-clear itself. A busy laptop can miss the test's
      // short first-sound wait, and then one more "lost" comes before the
      // next try gets the microphone: still right, only slower.
      await waitFor(
        () => news.whereType<TroubleNews>().last.trouble == MicTrouble.none,
      );
      await waitFor(() => recorder.totalDuration > stopped);
      expect(recorder.isRecording, isTrue);
    });

    test('a microphone that fails outright is asked for back', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final opens = mic.opens;

      mic.fail();
      await waitFor(() => mic.opens > opens && mic.isOpen);

      final before = recorder.totalDuration;
      await waitFor(() => recorder.totalDuration > before);
    });

    test('only silence coming in is said, and recording goes on', () async {
      // What a phone gives an app in the background during a call.
      await recorder.startRecording('rec-1');
      mic.db = -160;

      await waitFor(
        () => news.whereType<TroubleNews>().any(
          (n) => n.trouble == MicTrouble.silent,
        ),
      );
      expect(mic.isOpen, isTrue);

      mic.db = -25;
      await waitFor(
        () => news.whereType<TroubleNews>().last.trouble == MicTrouble.none,
      );
    });

    test('pausing lets go of the microphone and stops the time', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 60));

      await recorder.pauseRecording();
      expect(mic.isOpen, isFalse);
      expect(keepAlive.lastPaused, isTrue);
      final paused = recorder.totalDuration;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(recorder.totalDuration, paused);

      await recorder.resumeRecording();
      expect(mic.isOpen, isTrue);
      await waitFor(() => recorder.totalDuration > paused);
    });

    test('a long lecture moves to a new part without stopping', () async {
      mic.framesPerBeat = 60; // a minute of sound in about a quarter second
      await recorder.startRecording('rec-1', chunkMinutes: 1);

      await waitFor(() => news.whereType<PartNews>().isNotEmpty);
      final first = news.whereType<PartNews>().first.part;

      expect(first.index, 0);
      expect(first.length, greaterThanOrEqualTo(const Duration(minutes: 1)));
      // Not a word between the two: the microphone was never closed.
      expect(mic.opens, 1);
      expect(mic.closes, 0);

      final result = await recorder.stopRecording();
      // How many parts depends on how busy the computer is; that they are
      // numbered with no gap, and add up to everything heard, does not.
      final indexes = result!.parts.map((p) => p.index).toList();
      expect(indexes.length, greaterThanOrEqualTo(2));
      expect(indexes, List.generate(indexes.length, (i) => i));
      final sent = Duration(
        microseconds: mic.framesSent * 1024 * 1000000 ~/ 22050,
      );
      expect(
        (result.totalDuration - sent).abs(),
        lessThan(const Duration(milliseconds: 500)),
      );
    });

    test('running out of room asks for the recording to stop', () async {
      await recorder.startRecording('rec-1');
      freeBytes = 5 * 1024 * 1024;

      await waitFor(() => news.whereType<MustStopNews>().isNotEmpty);
      expect(
        news.whereType<MustStopNews>().single.reason,
        StopReason.storageFull,
      );
    });
  });

  group('stopping', () {
    test('saves every part and lets go of everything', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final result = await recorder.stopRecording();

      expect(result!.parts, hasLength(1));
      final part = result.parts.single;
      // No phone in a test to make the .m4a, so the part as recorded is
      // kept, and it plays: that is the fallback being tested too.
      expect(await File(part.path).exists(), isTrue);
      expect(part.length, greaterThan(Duration.zero));
      expect(mic.isOpen, isFalse);
      expect(recorder.isRecording, isFalse);
      expect(keepAlive.said.last, 'stop');
    });

    test('is written down before Android is told it is over', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Once Android is told, it may end the app at any moment.
      List<String>? toldWhenKept;
      await recorder.stopRecording(
        keep: (_) async => toldWhenKept = [...keepAlive.said],
      );

      expect(toldWhenKept, isNot(contains('stop')));
      expect(keepAlive.said.last, 'stop');
    });

    test('asking twice gives the same answer once', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      var kept = 0;
      final results = await Future.wait([
        recorder.stopRecording(keep: (_) async => kept++),
        recorder.stopRecording(keep: (_) async => kept++),
      ]);

      expect(identical(results[0], results[1]), isTrue);
      expect(kept, 1);
    });

    test('a failure writing it down still lets the recording end', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final result = await recorder.stopRecording(
        keep: (_) async => throw StateError('the database is locked'),
      );

      expect(result!.parts, isNotEmpty);
      expect(recorder.isRecording, isFalse);
    });

    test('stopping while paused keeps everything up to the pause', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await recorder.pauseRecording();
      final paused = recorder.totalDuration;

      final result = await recorder.stopRecording();

      expect(result!.totalDuration, paused);
    });

    test('a new recording after a stop starts clean', () async {
      await recorder.startRecording('rec-1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await recorder.stopRecording();

      await recorder.startRecording('rec-2');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final second = await recorder.stopRecording();

      expect(second!.recordingId, 'rec-2');
      expect(second.parts.single.path, startsWith(folder('rec-2').path));
    });
  });
}
