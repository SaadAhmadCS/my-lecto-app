import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../local/recording_dao.dart';
import '../local/recording_database.dart';
import 'audio_files.dart';

/// Finishes recordings that were cut off: the app was ended, crashed, or the
/// phone died mid-lecture. Run at launch, before anything can record.
///
/// Sound is on the phone within about a second of being spoken, so there is
/// nearly always something to finish: the parts already done, and the one
/// that was being recorded, which is made into a part here.
///
/// It also finds audio the list of lectures does not know about, which
/// happens when the phone could not write the lecture down, and puts it in
/// the list rather than leave it taking space where nobody can see it.
class RecordingRecoveryService {
  RecordingRecoveryService({
    required RecordingDao dao,
    AudioFiles files = const AudioFiles(),
    Future<Directory> Function()? recordingsRoot,
  }) : _dao = dao,
       _files = files,
       _root = recordingsRoot ?? _defaultRoot;

  final RecordingDao _dao;
  final AudioFiles _files;
  final Future<Directory> Function() _root;

  /// Where a deleted lecture's folder waits to be removed. Moving it there is
  /// one step that either happens or does not, so a lecture is never left
  /// half deleted, and nothing in here is ever found again as a lecture.
  static const trash = '.trash';

  static Future<Directory> _defaultRoot() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'recordings'));
  }

  /// Finish what was cut off. [activeId] is a recording under way right now,
  /// which is left alone.
  Future<List<RecoveredRecording>> recoverInterrupted({
    String? activeId,
  }) async {
    final root = await _root();
    await _emptyTrash(root);

    final recovered = <RecoveredRecording>[];
    for (final row in await _dao.listRecordings(status: 'recording')) {
      final id = row['id'] as String;
      if (id == activeId) continue;
      try {
        final result = await _recover(
          root,
          id,
          row['title'] as String? ?? 'Recording',
        );
        if (result != null) recovered.add(result);
      } catch (e) {
        debugPrint('RecordingRecovery: failed to recover $id: $e');
      }
    }

    try {
      recovered.addAll(await _adoptStrays(root, activeId: activeId));
    } catch (e) {
      debugPrint('RecordingRecovery: could not look for stray audio: $e');
    }
    return recovered;
  }

  Future<RecoveredRecording?> _recover(
    Directory root,
    String id,
    String title,
  ) async {
    final dir = Directory(p.join(root.path, id));
    final parts = await _finishParts(id, dir);
    final photos = await _dao.getPhotos(id);

    if (parts.isEmpty && photos.isEmpty) {
      if (await _holdsAnything(dir)) {
        // Something is still in there that could not be made sense of. It is
        // left, and so is the lecture, rather than guess.
        debugPrint(
          'RecordingRecovery: $id kept, it holds files not understood',
        );
        return null;
      }
      // Ended before a second was recorded: there is nothing to finish.
      debugPrint('RecordingRecovery: $id holds no sound, removing it');
      await _dao.deleteRecording(id);
      await _removeIfEmpty(dir);
      return null;
    }

    final total = parts.fold(Duration.zero, (sum, part) => sum + part);
    await _dao.updateRecording(
      id: id,
      status: 'completed',
      totalDurationMs: total.inMilliseconds,
    );
    debugPrint(
      'RecordingRecovery: recovered $id '
      '(${parts.length} part(s), ${total.inSeconds}s)',
    );
    return RecoveredRecording(recordingId: id, title: title, duration: total);
  }

  /// Make every part in [dir] one that plays, and write each down.
  /// Returns how long each lasts.
  Future<List<Duration>> _finishParts(String id, Directory dir) async {
    final listed = <int, Map<String, dynamic>>{
      for (final row in await _dao.getChunks(id))
        row['sequence_number'] as int: row,
    };
    final lengths = <Duration>[];
    if (!await dir.exists()) {
      for (final row in listed.values) {
        lengths.add(Duration(milliseconds: row['duration_ms'] as int? ?? 0));
      }
      return lengths;
    }

    final byIndex = <int, List<File>>{};
    for (final file in (await dir.list().toList()).whereType<File>()) {
      if (file.path.endsWith('.m4a.part')) {
        // A copy that was being made when the app was ended. The part it
        // was made from is still there.
        await _delete(file);
        continue;
      }
      final index = AudioFiles.indexOf(file.path);
      if (index != null) byIndex.putIfAbsent(index, () => []).add(file);
    }

    for (final index in {...listed.keys, ...byIndex.keys}.toList()..sort()) {
      final files = byIndex[index] ?? const <File>[];
      final raw = files.where((f) => AudioFiles.isRaw(f.path)).firstOrNull;
      final done = files.where((f) => !AudioFiles.isRaw(f.path)).firstOrNull;
      final row = listed[index];

      SavedPart? part;
      if (raw != null) {
        if (done != null) {
          // Ended between the copy being made and the original removed. The
          // copy was checked before it got its name, but is checked again.
          final length = await _lengthOrNull(done);
          if (length != null && length > Duration.zero) {
            part = SavedPart(
              index: index,
              path: done.path,
              length: length,
              bytes: await done.length(),
            );
            await _delete(raw);
          } else {
            await _delete(done);
          }
        }
        part ??= await _files.finish(raw, index: index);
        if (part == null) await _delete(raw); // Held no sound at all.
      } else if (done != null) {
        if (row != null && _samePath(row['file_path'], done.path)) {
          lengths.add(Duration(milliseconds: row['duration_ms'] as int? ?? 0));
          continue;
        }
        final length = await _lengthOrNull(done);
        if (length == null) {
          // The phone could not say. Kept and listed all the same, so it can
          // be played, shared or deleted like any other part; the player
          // works out how long it is.
          part = SavedPart(
            index: index,
            path: done.path,
            length: Duration(milliseconds: row?['duration_ms'] as int? ?? 0),
            bytes: await done.length(),
          );
        } else if (length == Duration.zero) {
          // An .m4a that was never finished, from before Lecto saved as it
          // recorded: no app can play it.
          await _delete(done);
          continue;
        } else {
          part = SavedPart(
            index: index,
            path: done.path,
            length: length,
            bytes: await done.length(),
          );
        }
      } else if (row != null) {
        // Listed, but its file is gone.
        lengths.add(Duration(milliseconds: row['duration_ms'] as int? ?? 0));
        continue;
      }

      if (part == null) continue;
      if (row == null ||
          !_samePath(row['file_path'], part.path) ||
          row['duration_ms'] != part.length.inMilliseconds) {
        await _dao.insertChunk(
          id: const Uuid().v4(),
          recordingId: id,
          sequenceNumber: index,
          filePath: part.path,
          durationMs: part.length.inMilliseconds,
          sizeBytes: part.bytes,
        );
      }
      lengths.add(part.length);
    }
    return lengths;
  }

  /// How long [file] plays for: zero when it cannot be played, null when the
  /// phone could not say.
  Future<Duration?> _lengthOrNull(File file) async {
    try {
      return await _files.lengthOf(file) ?? Duration.zero;
    } catch (e) {
      debugPrint('RecordingRecovery: could not measure ${file.path}: $e');
      return null;
    }
  }

  /// Folders of audio that no lecture in the list is for.
  Future<List<RecoveredRecording>> _adoptStrays(
    Directory root, {
    String? activeId,
  }) async {
    if (!await root.exists()) return const [];
    final known = {
      for (final row in await _dao.listRecordings()) row['id'] as String,
    };

    final adopted = <RecoveredRecording>[];
    for (final dir in (await root.list().toList()).whereType<Directory>()) {
      final id = p.basename(dir.path);
      if (id == trash || id == activeId || known.contains(id)) continue;

      final files = await dir.list(recursive: true).toList();
      final audio = files.whereType<File>().where(
        (f) => AudioFiles.indexOf(f.path) != null,
      );
      if (audio.isEmpty) {
        await _removeIfEmpty(dir);
        continue;
      }

      final when = (await dir.stat()).modified;
      final title = 'Recovered recording · ${when.day}/${when.month}';
      try {
        await _dao.insertRecording(
          id: id,
          subjectId: RecordingDatabase.unsortedSubjectId,
          title: title,
        );
        final result = await _recover(root, id, title);
        if (result != null) adopted.add(result);
      } catch (e) {
        debugPrint('RecordingRecovery: could not adopt $id: $e');
      }
    }
    return adopted;
  }

  /// Remove what was deleted, if it did not finish going last time.
  Future<void> _emptyTrash(Directory root) async {
    final bin = Directory(p.join(root.path, trash));
    try {
      if (await bin.exists()) await bin.delete(recursive: true);
    } catch (e) {
      debugPrint('RecordingRecovery: could not empty the bin: $e');
    }
  }

  /// Only ever removes a folder with nothing in it worth keeping.
  static Future<void> _removeIfEmpty(Directory dir) async {
    try {
      if (await _holdsAnything(dir)) return;
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('RecordingRecovery: could not tidy ${dir.path}: $e');
    }
  }

  static Future<bool> _holdsAnything(Directory dir) async {
    if (!await dir.exists()) return false;
    for (final file
        in (await dir.list(recursive: true).toList()).whereType<File>()) {
      if (await file.length() > 0) return true;
    }
    return false;
  }

  static bool _samePath(Object? listed, String path) =>
      listed is String && p.equals(listed, path);

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('RecordingRecovery: could not delete ${file.path}: $e');
    }
  }
}

class RecoveredRecording {
  final String recordingId;
  final String title;
  final Duration duration;

  const RecoveredRecording({
    required this.recordingId,
    required this.title,
    required this.duration,
  });
}
