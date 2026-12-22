import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/constants/app_constants.dart';

/// How much room the phone has left for recording.
class StorageMonitorService {
  StorageMonitorService({Future<int?> Function()? freeBytes})
    : _freeBytes = freeBytes ?? _askPhone;

  final Future<int?> Function() _freeBytes;

  /// A recording stops below this, keeping room to finish its last part and
  /// write it down.
  static const int fullThresholdMB = 20;

  /// What a minute of lecture takes, worked out from how it is recorded, with
  /// a little over for photos of the board.
  static const double mbPerMinute =
      AppConstants.audioBitRate / 8 * 60 / (1024 * 1024) * 1.1;

  /// Below this many minutes of room it is worth telling somebody.
  static const int lowMinutes = 180;

  static const _channel = MethodChannel('com.lecto.lecto/audio');

  Timer? _pollingTimer;
  final _statusController = StreamController<StorageStatus>.broadcast();

  /// Readings while a recording is on screen.
  Stream<StorageStatus> get statusStream => _statusController.stream;

  void startMonitoring({Duration interval = const Duration(seconds: 30)}) {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(interval, (_) => _report());
    _report();
  }

  void stopMonitoring() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  Future<void> _report() async {
    final status = await checkStorage();
    if (!_statusController.isClosed) _statusController.add(status);
  }

  Future<StorageStatus> checkStorage() async {
    int? bytes;
    try {
      bytes = await _freeBytes();
    } catch (e) {
      debugPrint('StorageMonitor: could not read free space: $e');
    }
    return StorageStatus.of(bytes);
  }

  /// Android says, and the `df` command answers if it cannot. Null when
  /// neither does: then nobody knows, and a lecture is never refused for it.
  static Future<int?> _askPhone() async {
    try {
      final bytes = await _channel
          .invokeMethod<int>('freeBytes')
          .timeout(const Duration(seconds: 5));
      if (bytes != null) return bytes;
    } catch (_) {
      // Not this platform, or an older build: try df.
    }
    try {
      final dir = await getApplicationDocumentsDirectory();
      final df = await Process.run('df', ['-k', dir.path]);
      if (df.exitCode != 0) return null;
      final lines = (df.stdout as String).trim().split('\n');
      final columns = lines.last.trim().split(RegExp(r'\s+'));
      final kb = columns.length >= 4 ? int.tryParse(columns[3]) : null;
      return kb == null ? null : kb * 1024;
    } catch (_) {
      return null;
    }
  }

  /// Get the path where recordings are stored.
  Future<String> getRecordingsDirectory() async {
    final dir = await getApplicationDocumentsDirectory();
    final recordingsDir = Directory('${dir.path}/recordings');
    if (!await recordingsDir.exists()) {
      await recordingsDir.create(recursive: true);
    }
    return recordingsDir.path;
  }

  void dispose() {
    stopMonitoring();
    _statusController.close();
  }
}

/// The room left, and what it means for recording.
class StorageStatus {
  const StorageStatus({
    required this.availableMB,
    required this.level,
    required this.estimatedMinutesRemaining,
  });

  /// From the free space Android reported, or null when it could not say.
  factory StorageStatus.of(int? freeBytes) {
    if (freeBytes == null || freeBytes < 0) {
      return const StorageStatus(
        availableMB: -1,
        level: StorageLevel.unknown,
        estimatedMinutesRemaining: -1,
      );
    }
    final mb = freeBytes ~/ (1024 * 1024);
    final minutes =
        ((mb - StorageMonitorService.fullThresholdMB) /
                StorageMonitorService.mbPerMinute)
            .floor()
            .clamp(0, 1 << 30);
    final level = mb <= StorageMonitorService.fullThresholdMB
        ? StorageLevel.full
        : minutes < 30
        ? StorageLevel.critical
        : minutes < StorageMonitorService.lowMinutes
        ? StorageLevel.warning
        : StorageLevel.normal;
    return StorageStatus(
      availableMB: mb,
      level: level,
      estimatedMinutesRemaining: minutes,
    );
  }

  final int availableMB;
  final StorageLevel level;

  /// Minutes of lecture that still fit, or -1 when nobody knows.
  final int estimatedMinutesRemaining;

  bool get isLow =>
      level == StorageLevel.warning ||
      level == StorageLevel.critical ||
      level == StorageLevel.full;

  /// Even a few minutes are worth recording. Not knowing is no reason to
  /// refuse a lecture either.
  bool get canRecord =>
      level == StorageLevel.unknown || estimatedMinutesRemaining >= 5;

  String get displayText {
    if (availableMB < 0) return 'Unknown';
    if (availableMB >= 1024) {
      return '${(availableMB / 1024).toStringAsFixed(1)} GB free';
    }
    return '$availableMB MB free';
  }

  /// "Room for 1 h 20 min more", when that is worth saying.
  String? get roomLeft {
    if (!isLow || estimatedMinutesRemaining < 0) return null;
    final m = estimatedMinutesRemaining;
    final time = m >= 60
        ? '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${m % 60} min'}'
        : '$m min';
    return 'Room for about $time more';
  }
}

enum StorageLevel { normal, warning, critical, full, unknown }
