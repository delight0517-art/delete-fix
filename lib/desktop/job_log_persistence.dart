import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'app_build_identity.dart';

/// Persists the active job log so an abrupt quit (macOS jetsam during Xcode)
/// still leaves a tail on disk.
class JobLogPersistence {
  JobLogPersistence._();

  static const String _folderName = 'Delete Fix';
  static const String _activeLogName = 'active_job.log';
  static const String _metaName = 'active_job_meta.json';

  static String get _logDir {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/$_folderName';
  }

  static String get activeLogPath => '$_logDir/$_activeLogName';
  static String get metaPath => '$_logDir/$_metaName';

  static Timer? _flushTimer;
  static List<String>? _pendingTail;
  static const int _maxLinesOnDisk = 400;

  /// Call when a long-running job starts (iOS reinstall / self-build).
  static Future<void> beginJob({
    required String jobId,
    required String title,
    required String subtitle,
    String? phase,
    String? projectPath,
    String? deviceId,
    String? bundleId,
  }) async {
    await _ensureDir();
    final File f = File(activeLogPath);
    await f.writeAsString(
      '[${DateTime.now().toIso8601String()}] job start · '
      '${AppBuildIdentity.instance.versionPlusBuild}\n'
      'title=$title subtitle=$subtitle\n'
      'project=${projectPath ?? "—"}\n'
      'device=${deviceId ?? "—"} bundle=${bundleId ?? "—"}\n\n',
    );
    await _writeMeta(<String, Object?>{
      'jobId': jobId,
      'title': title,
      'subtitle': subtitle,
      'phase': phase ?? 'job_running',
      'projectPath': projectPath,
      'deviceId': deviceId,
      'bundleId': bundleId,
      'appBuild': AppBuildIdentity.instance.versionPlusBuild,
      'startedAt': DateTime.now().toIso8601String(),
    });
  }

  static void appendLines(List<String> lines) {
    if (lines.isEmpty) return;
    // Keep a reference, not a copy. Caller (Job.appendLine) hands us the
    // same `log` list on every line; copying it 200×/s during a chatty
    // xcodebuild was a major Dart-heap pressure source. The snapshot is
    // taken once per delayed flush in _flushPending below.
    _pendingTail = lines;
    _flushTimer ??= Timer(const Duration(milliseconds: 1500), () {
      _flushTimer = null;
      unawaited(_flushPending());
    });
  }

  static Future<void> flushNow(List<String> lines) async {
    _pendingTail = List<String>.from(lines);
    await _flushPending();
  }

  static Future<void> endJob() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pendingTail != null) {
      await _flushPending();
    }
    await _writeMeta(<String, Object?>{
      'endedAt': DateTime.now().toIso8601String(),
    });
  }

  static Future<List<String>> readTail({int maxLines = 120}) async {
    try {
      final File f = File(activeLogPath);
      if (!await f.exists()) return const <String>[];
      final List<String> all = await f.readAsLines();
      if (all.length <= maxLines) return all;
      return all.sublist(all.length - maxLines);
    } catch (_) {
      return const <String>[];
    }
  }

  static Future<Map<String, dynamic>?> readMeta() async {
    try {
      final File f = File(metaPath);
      if (!await f.exists()) return null;
      final String raw = await f.readAsString();
      if (raw.trim().isEmpty) return null;
      return Map<String, dynamic>.from(
        jsonDecode(raw) as Map<dynamic, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> _flushPending() async {
    final List<String>? tailRef = _pendingTail;
    if (tailRef == null || tailRef.isEmpty) return;
    _pendingTail = null;
    try {
      await _ensureDir();
      // Snapshot now — the underlying list may mutate during the async
      // write. sublist already copies; List<String>.of copies the else case.
      final List<String> snapshot = tailRef.length > _maxLinesOnDisk
          ? tailRef.sublist(tailRef.length - _maxLinesOnDisk)
          : List<String>.of(tailRef);
      await File(activeLogPath).writeAsString('${snapshot.join('\n')}\n');
    } catch (_) {}
  }

  static Future<void> _ensureDir() async {
    final Directory d = Directory(_logDir);
    if (!await d.exists()) {
      await d.create(recursive: true);
    }
  }

  static Future<void> _writeMeta(Map<String, Object?> patch) async {
    try {
      await _ensureDir();
      Map<String, dynamic> cur = <String, dynamic>{};
      final File f = File(metaPath);
      if (await f.exists()) {
        final String raw = await f.readAsString();
        if (raw.trim().isNotEmpty) {
          cur = Map<String, dynamic>.from(
            jsonDecode(raw) as Map<dynamic, dynamic>,
          );
        }
      }
      cur.addAll(patch);
      await f.writeAsString(jsonEncode(cur));
    } catch (_) {}
  }
}
