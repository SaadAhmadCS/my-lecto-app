import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'adts.dart';

/// A part of a lecture that is finished and on the phone.
class SavedPart {
  const SavedPart({
    required this.index,
    required this.path,
    required this.length,
    required this.bytes,
  });

  /// 0 for the first part of the lecture.
  final int index;
  final String path;
  final Duration length;
  final int bytes;
}

/// The files of a recording: what they are called, and turning what was
/// written during the lecture into one every app can open.
class AudioFiles {
  const AudioFiles();

  static const _channel = MethodChannel('com.lecto.lecto/audio');

  /// Copying a part takes well under a second. This is only here so that a
  /// phone that never answers cannot stop a lecture from being saved.
  static const _patience = Duration(minutes: 2);

  static final _name = RegExp(r'^chunk_(\d{3})\.(m4a|aac)$');

  /// What a part is called while it is being recorded.
  static String rawName(int index) =>
      'chunk_${index.toString().padLeft(3, '0')}.aac';

  /// Which part [path] is, or null when it is not one.
  static int? indexOf(String path) {
    final match = _name.firstMatch(p.basename(path));
    return match == null ? null : int.parse(match[1]!);
  }

  static bool isRaw(String path) => path.endsWith('.aac');

  /// Put the sound in [raw] into an .m4a beside it and remove [raw].
  ///
  /// [raw] itself is kept and used if that cannot be done, or if the result
  /// turns out shorter than what was recorded: it plays too, and it is the
  /// only copy there is. Null when [raw] holds no sound at all.
  Future<SavedPart?> finish(File raw, {required int index}) async {
    final recorded = await lengthOfRaw(raw);
    if (recorded == Duration.zero) return null;

    final asIs = SavedPart(
      index: index,
      path: raw.path,
      length: recorded,
      bytes: await raw.length(),
    );

    final done = File(p.setExtension(raw.path, '.m4a'));
    final unfinished = File('${done.path}.part');
    try {
      await _channel
          .invokeMethod<Object?>('mergeChunks', {
            'inputs': [raw.path],
            'output': unfinished.path,
          })
          .timeout(_patience);
      final length = await lengthOf(unfinished);
      if (length == null || !_same(length, recorded)) {
        debugPrint('AudioFiles: $length instead of $recorded, keeping the raw');
        await _delete(unfinished);
        return asIs;
      }
      await unfinished.rename(done.path);
      final part = SavedPart(
        index: index,
        path: done.path,
        length: recorded,
        bytes: await done.length(),
      );
      await _delete(raw);
      return part;
    } catch (e) {
      debugPrint('AudioFiles: could not finish ${raw.path}: $e');
      await _delete(unfinished);
      return asIs;
    }
  }

  /// How long the sound in [file] lasts, or null when it cannot be played.
  Future<Duration?> lengthOf(File file) async {
    if (!await file.exists()) return null;
    if (isRaw(file.path)) {
      final length = await lengthOfRaw(file);
      return length == Duration.zero ? null : length;
    }
    final ms = await _channel
        .invokeMethod<int>('lengthOf', {'path': file.path})
        .timeout(_patience);
    return ms == null ? null : Duration(milliseconds: ms);
  }

  /// The same for a part as it was written, which needs nothing but the file.
  static Future<Duration> lengthOfRaw(File raw) async {
    if (!await raw.exists()) return Duration.zero;
    final open = await raw.open();
    try {
      var frames = 0;
      var rate = 0;
      var rest = Uint8List(0);
      while (true) {
        final read = await open.read(256 * 1024);
        if (read.isEmpty) break;
        final audio = rest.isEmpty
            ? read
            : (BytesBuilder(copy: false)
                    ..add(rest)
                    ..add(read))
                  .takeBytes();
        final found = Adts.read(audio);
        frames += found.frames;
        if (found.rate > 0) rate = found.rate;
        rest = Uint8List.sublistView(audio, found.wholeBytes);
        // Longer than any one frame can be: this is not a frame cut short at
        // the end of a read, so what follows is not sound.
        if (rest.length > 8192) break;
      }
      return Adts.lengthOf(frames, rate);
    } finally {
      await open.close();
    }
  }

  /// The copy may be a hair shorter; a whole second or two means sound is gone.
  static bool _same(Duration copy, Duration recorded) =>
      copy + const Duration(milliseconds: 1500) >= recorded;

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('AudioFiles: could not delete ${file.path}: $e');
    }
  }
}
