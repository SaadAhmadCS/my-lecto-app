import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'adts.dart';

/// One part of a lecture, put on the phone's storage while it is being spoken.
///
/// An .m4a only becomes playable when it is closed properly, so an app that
/// was ended in the middle of one lost everything since the last part: up to a
/// quarter of an hour. Plain AAC has no ending to wait for. The file is good at
/// every moment, and being ended costs about the last second.
class AudioPart {
  AudioPart({required this.index, required this.file, required this.rate});

  /// 0 for the first part of the lecture.
  final int index;
  final File file;

  /// How fast it is recorded, if the sound itself does not say.
  final int rate;

  final BytesBuilder _waiting = BytesBuilder(copy: false);
  RandomAccessFile? _open;
  Future<void> _busy = Future.value();
  int _written = 0;
  int _frames = 0;
  int? _heardRate;

  /// How much sound it holds, counted from the sound and not from a clock.
  Duration get length => Adts.lengthOf(_frames, _heardRate ?? rate);

  bool get isEmpty => _frames == 0;

  /// Take [audio] in. Nothing here waits, so sound can never be held up by
  /// storage that is slow for a moment.
  void add(Uint8List audio) {
    if (audio.isEmpty) return;
    _waiting.add(audio);
    final read = Adts.read(audio);
    if (read.frames > 0) {
      _frames += read.frames;
      _heardRate = read.rate;
    } else {
      // Not a header we know. The recorder hands over one piece at a time.
      _frames += 1;
    }
  }

  /// Write everything that has come in so far. [surely] also makes the phone
  /// put it on the storage chip itself, so that pulling the battery is safe.
  Future<void> save({bool surely = false}) => _queue(() => _save(surely));

  /// Write what is left and let go of the file.
  Future<void> close() => _queue(() async {
    try {
      await _save(true);
    } finally {
      final open = _open;
      _open = null;
      await open?.close();
    }
  });

  Future<void> _save(bool surely) async {
    if (_waiting.isEmpty && _open == null) return;
    final open = _open ??= await file.open(mode: FileMode.write);

    if (_waiting.isNotEmpty) {
      final audio = _waiting.takeBytes();
      try {
        await open.writeFrom(audio);
        _written += audio.length;
      } catch (_) {
        // Half of it may have fitted. Cut the file back to the last whole
        // piece and keep the sound in memory, so trying again neither loses
        // any of it nor writes any of it twice.
        try {
          await open.truncate(_written);
          await open.setPosition(_written);
        } catch (_) {
          // The next attempt will say what is wrong.
        }
        final since = _waiting.takeBytes();
        _waiting
          ..add(audio)
          ..add(since);
        rethrow;
      }
    }
    if (surely) await open.flush();
  }

  /// One thing at a time: a file cannot be written twice at once.
  Future<void> _queue(Future<void> Function() work) {
    final turn = _busy.then((_) => work());
    _busy = turn.catchError((_) {});
    return turn;
  }
}
