import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../core/di/service_locator.dart';
import '../../../../core/errors/error_messages.dart';
import '../../../../core/services/audio_merge_service.dart';
import '../local/parts_progress.dart';
import '../local/recording_dao.dart';
import 'audio_recorder_service.dart';
import 'recording_recovery_service.dart';

/// The lecture being deleted is still being recorded.
class StillRecordingException implements Exception, ExplainedError {
  const StillRecordingException();

  @override
  String get message => 'This lecture is still being recorded. Stop it first.';

  @override
  String toString() => message;
}

/// Deletes a recording everywhere it exists on this device.
///
/// Deleting used to remove database rows only, leaving the audio behind
/// forever. Here the audio is the only copy there is, so it has to go too.
class RecordingDeletionService {
  final RecordingDao _dao;
  final Future<Directory> Function(String recordingId) _recordingDir;
  final bool Function(String recordingId) _isRecording;

  RecordingDeletionService({
    required RecordingDao dao,
    Future<Directory> Function(String)? recordingDir,
    bool Function(String recordingId)? isRecording,
  }) : this._(
         dao,
         recordingDir ?? _defaultRecordingDir,
         isRecording ?? _beingRecorded,
       );

  RecordingDeletionService._(this._dao, this._recordingDir, this._isRecording);

  static Future<Directory> _defaultRecordingDir(String recordingId) async {
    final docsDir = await getApplicationDocumentsDirectory();
    return Directory('${docsDir.path}/recordings/$recordingId');
  }

  static bool _beingRecorded(String recordingId) =>
      sl.isRegistered<AudioRecorderService>() &&
      sl<AudioRecorderService>().currentRecordingId == recordingId;

  /// Remove [recordingId]'s rows, audio, photos and any merged copy.
  ///
  /// The folder is moved aside first, in one step, and only removed once the
  /// lecture is out of the list: if the phone dies in between, the next start
  /// finishes removing it, and a lecture is never half deleted, nor found
  /// again later as a lecture nobody knows about.
  ///
  /// Throws [StillRecordingException] for the lecture being recorded.
  Future<void> delete(String recordingId) async {
    if (_isRecording(recordingId)) throw const StillRecordingException();

    final photos = await _photoPaths(recordingId);
    final dir = await _recordingDir(recordingId);
    final binned = await _moveToBin(dir, recordingId);

    try {
      await _dao.deleteRecording(recordingId);
    } catch (e) {
      // Still in the list, so its files go back where it can find them.
      if (binned != null) {
        try {
          await binned.rename(dir.path);
        } catch (e) {
          debugPrint('RecordingDeletion: could not put the files back: $e');
        }
      }
      rethrow;
    }

    await _remove(binned ?? dir);
    for (final path in photos) {
      await _removeFile(path);
    }
    await PartsProgress.forget(recordingId);
    // The merged copy made for sharing lives in the cache directory, so it
    // would otherwise outlive the recording it came from.
    await AudioMergeService.clearCache(recordingId);
  }

  Future<List<String>> _photoPaths(String recordingId) async {
    try {
      return [
        for (final photo in await _dao.getPhotos(recordingId))
          if (photo['file_path'] case final String path) path,
      ];
    } catch (e) {
      debugPrint('RecordingDeletion: could not list photos: $e');
      return const [];
    }
  }

  static Future<Directory?> _moveToBin(
    Directory dir,
    String recordingId,
  ) async {
    try {
      if (!await dir.exists()) return null;
      final bin = Directory(
        p.join(p.dirname(dir.path), RecordingRecoveryService.trash),
      );
      await bin.create(recursive: true);
      return await dir.rename(
        p.join(
          bin.path,
          '$recordingId-${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
    } catch (e) {
      debugPrint('RecordingDeletion: could not move the files aside: $e');
      return null;
    }
  }

  /// Failures here are logged, not thrown: leaving a stray file behind is a
  /// better outcome than a recording the user cannot remove.
  static Future<void> _remove(Directory dir) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('RecordingDeletion: could not delete audio: $e');
    }
  }

  static Future<void> _removeFile(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('RecordingDeletion: could not delete a photo: $e');
    }
  }
}
