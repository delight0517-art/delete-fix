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
  Map<int, int> cpuMicrosByPid,
  Map<int, String?> processStartByPid,
  int processCount,
  List<int> processIds,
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
  static const Set<String> _workloadTimingLabels = <String>{
    'project-scan',
    'mac-app-scan',
    'deploy-backlog',
    'scan-fingerprint',
  };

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
  Map<int, int> _previousCpuMicrosByPid = <int, int>{};
  Map<int, String?> _previousProcessStartByPid = <int, String?>{};
  DateTime? _previousAt;
  String? _lastPrunedDay;
  final Map<String, _RuntimeWorkloadTiming> _workloadTimings =
      <String, _RuntimeWorkloadTiming>{};

  void start() {
    if (_timer != null || !Platform.isMacOS || logDirectory == null) return;
    _timer = Timer.periodic(interval, (_) => unawaited(sampleNow()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Keeps only fixed workload labels; callers must never pass paths or titles.
  void recordWorkloadTiming(String label, Duration elapsed) {
    if (!_workloadTimingLabels.contains(label)) return;
    final int micros = elapsed.inMicroseconds < 0 ? 0 : elapsed.inMicroseconds;
    final _RuntimeWorkloadTiming current =
        _workloadTimings[label] ?? _RuntimeWorkloadTiming();
    current.count += 1;
    current.totalMicros += micros;
    if (micros > current.maxMicros) current.maxMicros = micros;
    _workloadTimings[label] = current;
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
      int cpuDeltaMicros = 0;
      bool hasCpuBaseline = false;
      for (final MapEntry<int, int> entry in metrics.cpuMicrosByPid.entries) {
        final int? previous = _previousCpuMicrosByPid[entry.key];
        final String? start = metrics.processStartByPid[entry.key];
        if (previous == null ||
            start == null ||
            _previousProcessStartByPid[entry.key] != start ||
            entry.value < previous) {
          continue;
        }
        hasCpuBaseline = true;
        cpuDeltaMicros += entry.value - previous;
      }
      final double? cpuPercent =
          elapsedMicros == null || elapsedMicros <= 0 || !hasCpuBaseline
          ? null
          : cpuDeltaMicros * 100 / elapsedMicros;
      _previousAt = at;
      _previousCpuMicrosByPid = Map<int, int>.of(metrics.cpuMicrosByPid);
      _previousProcessStartByPid = Map<int, String?>.of(
        metrics.processStartByPid,
      );

      final Map<String, int> activity = _readActivity();
      final Map<String, Map<String, int>> workloadTimingsMs =
          <String, Map<String, int>>{
            for (final MapEntry<String, _RuntimeWorkloadTiming> entry
                in _workloadTimings.entries)
              entry.key: <String, int>{
                'count': entry.value.count,
                'total': (entry.value.totalMicros / 1000).round(),
                'max': (entry.value.maxMicros / 1000).round(),
              },
          };
      _workloadTimings.clear();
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
        'ownedProcessCount': metrics.processCount,
        'ownedProcessPids': metrics.processIds.take(20).toList(),
        'omittedOwnedProcessCount': (metrics.processCount - 20).clamp(
          0,
          metrics.processCount,
        ),
        'lifecycle': _safeLifecycle(_readLifecycle()),
        'activeOperationCount': activity.values.fold<int>(
          0,
          (int total, int count) => total + count,
        ),
        'activityByWorkload': _safeActivity(activity),
        'workloadTimingsMs': workloadTimingsMs,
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
      cpuMicrosByPid: <int, int>{processId: cpuMicros},
      processStartByPid: const <int, String?>{},
      processCount: 1,
      processIds: <int>[processId],
    );
  }

  /// Parses the privacy-minimal process snapshot and attributes only the root
  /// process and its current descendants. No names, paths, or arguments are
  /// requested from `ps`.
  static RuntimeProcessMetrics? parseMacPsSnapshot(
    String output, {
    required int rootPid,
  }) {
    final Map<
      int,
      ({int parentPid, int cpuMicros, int rssBytes, String? processStart})
    >
    rows =
        <
          int,
          ({int parentPid, int cpuMicros, int rssBytes, String? processStart})
        >{};
    for (final String raw in output.split('\n')) {
      final RegExpMatch? match = RegExp(
        r'^\s*(\d+)\s+(\d+)\s+(\S+)\s+(\d+)\s*(.*)$',
      ).firstMatch(raw);
      if (match == null) continue;
      final int? processId = int.tryParse(match.group(1)!);
      final int? parentPid = int.tryParse(match.group(2)!);
      final int? cpuMicros = _parseCpuTime(match.group(3)!);
      final int? rssKb = int.tryParse(match.group(4)!);
      final String? processStart = match.group(5)!.trim().isEmpty
          ? null
          : match.group(5)!.trim();
      if (processId == null ||
          processId <= 0 ||
          parentPid == null ||
          parentPid < 0 ||
          cpuMicros == null ||
          rssKb == null ||
          rssKb < 0) {
        continue;
      }
      rows[processId] = (
        parentPid: parentPid,
        cpuMicros: cpuMicros,
        rssBytes: rssKb * 1024,
        processStart: processStart,
      );
    }
    final root = rows[rootPid];
    if (root == null) return null;
    final Map<int, List<int>> children = <int, List<int>>{};
    for (final MapEntry<
          int,
          ({int parentPid, int cpuMicros, int rssBytes, String? processStart})
        >
        row
        in rows.entries) {
      children.putIfAbsent(row.value.parentPid, () => <int>[]).add(row.key);
    }
    final Set<int> owned = <int>{rootPid};
    final List<int> pending = <int>[rootPid];
    while (pending.isNotEmpty) {
      final int parent = pending.removeLast();
      for (final int child in children[parent] ?? const <int>[]) {
        if (owned.add(child)) pending.add(child);
      }
    }
    final Map<int, int> cpuByPid = <int, int>{
      for (final int processId in owned) processId: rows[processId]!.cpuMicros,
    };
    final Map<int, String?> startsByPid = <int, String?>{
      for (final int processId in owned)
        processId: rows[processId]!.processStart,
    };
    final List<int> pids = owned.toList()..sort();
    return (
      cpuMicros: cpuByPid.values.fold<int>(
        0,
        (int total, int value) => total + value,
      ),
      rssBytes: owned.fold<int>(
        0,
        (int total, int processId) => total + rows[processId]!.rssBytes,
      ),
      pid: rootPid,
      parentPid: root.parentPid,
      cpuMicrosByPid: cpuByPid,
      processStartByPid: startsByPid,
      processCount: owned.length,
      processIds: pids,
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
      '-A',
      '-o',
      'pid=',
      '-o',
      'ppid=',
      '-o',
      'time=',
      '-o',
      'rss=',
      '-o',
      'lstart=',
    ]);
    if (result.exitCode != 0) return null;
    return parseMacPsSnapshot(result.stdout.toString(), rootPid: pid);
  }

  static Map<String, int> _activeWorkloadCounts() {
    final Map<String, int> counts = <String, int>{};
    for (final operation in LagOperationTracker.instance.activeOperations) {
      final String key = operation.workloadClass.label;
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
      'expected_heavy',
      'maintenance',
      'unexpected_jank',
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

class _RuntimeWorkloadTiming {
  int count = 0;
  int totalMicros = 0;
  int maxMicros = 0;
}
