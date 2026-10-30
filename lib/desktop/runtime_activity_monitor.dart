import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'lag_operation_tracker.dart';

typedef RuntimeProcessMetrics = ({
  int cpuMicros,
  int rssBytes,
  int pid,
  int? parentPid,
});

/// Low-rate, local-only process metrics for diagnosing battery and UI reports.
/// Records process identity only to correlate CPU with this app's own process;
/// no operation names, paths, command arguments, or account/device IDs.
class RuntimeActivityMonitor {
  RuntimeActivityMonitor({
    required this.logDirectory,
    Future<RuntimeProcessMetrics?> Function()? readMetrics,
    int Function()? processId,
    Map<String, int> Function()? readActivity,
    String? Function()? readLifecycle,
    DateTime Function()? now,
    this.interval = const Duration(minutes: 1),
    this.maxDailyBytes = 512 * 1024,
    this.retentionDays = 7,
  }) : _readMetrics = readMetrics ?? _readMacMetrics,
       _processId = processId ?? (() => pid),
       _readActivity = readActivity ?? _activeWorkloadCounts,
       _readLifecycle = readLifecycle ?? _appLifecycle,
       _now = now ?? DateTime.now;

  static final RuntimeActivityMonitor instance = RuntimeActivityMonitor(
    logDirectory: _defaultLogDirectory,
  );

  static const Duration _sampleTimeout = Duration(seconds: 3);

  final Directory? logDirectory;
  final Future<RuntimeProcessMetrics?> Function() _readMetrics;
  final int Function() _processId;
  final Map<String, int> Function() _readActivity;
  final String? Function() _readLifecycle;
  final DateTime Function() _now;
  final Duration interval;
  final int maxDailyBytes;
  final int retentionDays;

  Timer? _timer;
  bool _sampling = false;
  int? _previousCpuMicros;
  DateTime? _previousAt;
  String? _lastPrunedDay;

  void start() {
    if (_timer != null || !Platform.isMacOS || logDirectory == null) return;
    _timer = Timer.periodic(interval, (_) => unawaited(sampleNow()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<bool> sampleNow() async {
    if (_sampling || logDirectory == null) return false;
    _sampling = true;
    try {
      final RuntimeProcessMetrics? metrics = await _readMetrics().timeout(
        _sampleTimeout,
      );
      if (metrics == null) return false;
      final int appPid = _processId();
      if (metrics.pid != appPid) return false;

      final DateTime at = _now();
      final int? elapsedMicros = _previousAt == null
          ? null
          : at.difference(_previousAt!).inMicroseconds;
      final int? cpuDeltaMicros = _previousCpuMicros == null
          ? null
          : metrics.cpuMicros - _previousCpuMicros!;
      final double? cpuPercent =
          elapsedMicros == null ||
              elapsedMicros <= 0 ||
              cpuDeltaMicros == null ||
              cpuDeltaMicros < 0
          ? null
          : cpuDeltaMicros * 100 / elapsedMicros;
      _previousAt = at;
      _previousCpuMicros = metrics.cpuMicros;

      final Map<String, int> activity = _readActivity();
      final Map<String, dynamic> row = <String, dynamic>{
        'at': at.toIso8601String(),
        'processOwner': <String, dynamic>{
          'app': 'Delete Fix',
          'bundleId': 'dev.rogan.deletefix',
          'pid': appPid,
          if (metrics.parentPid != null) 'parentPid': metrics.parentPid,
        },
        'cpuPercent': cpuPercent == null
            ? null
            : double.parse(cpuPercent.toStringAsFixed(1)),
        'cpuUnit': 'logical-core-percent',
        'rssBytes': metrics.rssBytes,
        'lifecycle': _safeLifecycle(_readLifecycle()),
        'activeOperationCount': activity.values.fold<int>(
          0,
          (int total, int count) => total + count,
        ),
        'activityByWorkload': _safeActivity(activity),
      };
      await _append(row, at);
      return true;
    } catch (_) {
      return false;
    } finally {
      _sampling = false;
    }
  }

  Future<void> _append(Map<String, dynamic> row, DateTime at) async {
    final Directory directory = logDirectory!;
    await directory.create(recursive: true);
    final String day = _dayKey(at);
    if (_lastPrunedDay != day) {
      await _pruneOldFiles(directory, at, day);
      _lastPrunedDay = day;
    }
    final File file = File('${directory.path}/runtime-activity-$day.jsonl');
    final String line = '${jsonEncode(row)}\n';
    int length = 0;
    try {
      length = await file.length();
    } catch (_) {}
    if (length + utf8.encode(line).length > maxDailyBytes) return;
    await file.writeAsString(line, mode: FileMode.append, flush: false);
  }

  Future<void> _pruneOldFiles(
    Directory directory,
    DateTime now,
    String today,
  ) async {
    final DateTime cutoff = now.subtract(Duration(days: retentionDays));
    try {
      await for (final FileSystemEntity entity in directory.list()) {
        if (entity is! File) continue;
        final RegExpMatch? match = RegExp(
          r'^runtime-activity-(\d{4}-\d{2}-\d{2})\.jsonl$',
        ).firstMatch(entity.uri.pathSegments.last);
        if (match == null || match.group(1) == today) continue;
        final DateTime? date = DateTime.tryParse(match.group(1)!);
        if (date != null && date.isBefore(cutoff)) {
          await entity.delete();
        }
      }
    } catch (_) {}
  }

  static RuntimeProcessMetrics? parseMacPsOutput(String output) {
    final List<String> fields = output.trim().split(RegExp(r'\s+'));
    if (fields.length < 4) return null;
    final int? processId = int.tryParse(fields[0]);
    final int? parentPid = int.tryParse(fields[1]);
    final int? cpuMicros = _parseCpuTime(fields[2]);
    final int? rssKb = int.tryParse(fields[3]);
    if (processId == null ||
        processId <= 0 ||
        parentPid == null ||
        parentPid < 0 ||
        cpuMicros == null ||
        rssKb == null ||
        rssKb < 0) {
      return null;
    }
    return (
      cpuMicros: cpuMicros,
      rssBytes: rssKb * 1024,
      pid: processId,
      parentPid: parentPid,
    );
  }

  static int? _parseCpuTime(String value) {
    final List<String> daySplit = value.split('-');
    if (daySplit.length > 2) return null;
    final int days = daySplit.length == 2 ? int.tryParse(daySplit[0]) ?? -1 : 0;
    if (days < 0) return null;
    final List<String> parts = daySplit.last.split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    final int secondsIndex = parts.length - 1;
    final double? seconds = double.tryParse(parts[secondsIndex]);
    if (seconds == null || seconds < 0 || seconds >= 60) return null;
    final int minutes = int.tryParse(parts[secondsIndex - 1]) ?? -1;
    if (minutes < 0 || minutes >= 60) return null;
    final int hours = parts.length == 3 ? int.tryParse(parts[0]) ?? -1 : 0;
    if (hours < 0 || hours >= 24) return null;
    return (((days * 24 + hours) * 60 + minutes) * 60 * 1e6 + seconds * 1e6)
        .round();
  }

  static Future<RuntimeProcessMetrics?> _readMacMetrics() async {
    if (!Platform.isMacOS) return null;
    final ProcessResult result = await Process.run('/bin/ps', <String>[
      '-p',
      '$pid',
      '-o',
      'pid=',
      '-o',
      'ppid=',
      '-o',
      'time=',
      '-o',
      'rss=',
    ]);
    if (result.exitCode != 0) return null;
    return parseMacPsOutput(result.stdout.toString());
  }

  static Map<String, int> _activeWorkloadCounts() {
    final Map<String, int> counts = <String, int>{};
    for (final operation in LagOperationTracker.instance.activeOperations) {
      final String key = operation.workloadClass.name;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts;
  }

  static String? _appLifecycle() {
    try {
      return WidgetsBinding.instance.lifecycleState?.name;
    } catch (_) {
      return null;
    }
  }

  static Map<String, int> _safeActivity(Map<String, int> activity) {
    const Set<String> allowed = <String>{
      'expectedHeavy',
      'maintenance',
      'unexpectedJank',
    };
    return <String, int>{
      for (final MapEntry<String, int> entry in activity.entries)
        if (allowed.contains(entry.key) && entry.value > 0)
          entry.key: entry.value,
    };
  }

  static String _safeLifecycle(String? lifecycle) {
    const Set<String> allowed = <String>{
      'detached',
      'resumed',
      'inactive',
      'hidden',
      'paused',
    };
    return allowed.contains(lifecycle) ? lifecycle! : 'unknown';
  }

  static Directory? get _defaultLogDirectory {
    final String? home = Platform.environment['HOME'];
    if (!Platform.isMacOS || home == null || home.isEmpty) return null;
    return Directory('$home/Library/Logs/Delete Fix');
  }

  static String _dayKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}
