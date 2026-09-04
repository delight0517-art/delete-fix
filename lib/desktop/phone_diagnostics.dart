import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'iphone_storage_probe.dart';
import 'jobs.dart';
import 'memory_safe_mode.dart';
import 'silent_log.dart';

/// One snapshot of "what is happening on the phone right now".
///
/// Everything is nullable because different `xcrun devicectl` versions return
/// different fields — we surface whatever we can read.
@immutable
class DiagnosticsSnapshot {
  const DiagnosticsSnapshot({
    required this.takenAt,
    required this.deviceName,
    required this.osVersion,
    required this.modelName,
    required this.batteryPercent,
    required this.charging,
    required this.runningProcesses,
    required this.foregroundProcessName,
    required this.totalStorageBytes,
    required this.freeStorageBytes,
    required this.developerApps,
    required this.errors,
    required this.commandLog,
  });

  factory DiagnosticsSnapshot.empty() => DiagnosticsSnapshot(
        takenAt: DateTime.now(),
        deviceName: null,
        osVersion: null,
        modelName: null,
        batteryPercent: null,
        charging: null,
        runningProcesses: const <RunningProcess>[],
        foregroundProcessName: null,
        totalStorageBytes: null,
        freeStorageBytes: null,
        developerApps: const <IphoneInstalledDevApp>[],
        errors: const <String>[],
        commandLog: const <String>[],
      );

  final DateTime takenAt;

  final String? deviceName;
  final String? osVersion;
  final String? modelName;

  final int? batteryPercent;
  final bool? charging;

  final List<RunningProcess> runningProcesses;
  final String? foregroundProcessName;

  final int? totalStorageBytes;
  final int? freeStorageBytes;

  /// Developer builds on the phone (`devicectl device info apps`).
  final List<IphoneInstalledDevApp> developerApps;

  /// Soft errors collected while gathering this snapshot — shown next to a
  /// "?" badge so the user knows which numbers we couldn't read.
  final List<String> errors;

  /// One line per `xcrun devicectl` invocation we ran for this snapshot.
  /// Useful so the user can tell what is currently being calculated.
  final List<String> commandLog;
}

@immutable
class RunningProcess {
  const RunningProcess({
    required this.pid,
    required this.name,
    required this.executable,
  });

  final int pid;
  final String name;
  final String? executable;
}

/// Polls `xcrun devicectl` every [interval] and broadcasts the result.
class PhoneDiagnosticsService extends ChangeNotifier {
  PhoneDiagnosticsService();

  Duration interval = const Duration(seconds: 5);
  String? _deviceId;
  Timer? _timer;
  bool _busy = false;

  DiagnosticsSnapshot? _last;
  DiagnosticsSnapshot? get last => _last;

  bool get isPolling => _timer != null;

  /// Stops periodic polls so `device info apps` (home screen) does not race
  /// `device info processes` + storage probes on the same CoreDevice tunnel.
  void enterAppsInventoryQuietPeriod() {
    _timer?.cancel();
    _timer = null;
  }

  /// Restarts periodic polling after app inventory when [resumePolling] is true
  /// and the user is still on [deviceId]. Skip when [start] will run next.
  void leaveAppsInventoryQuietPeriod(
    String? deviceId, {
    required bool resumePolling,
  }) {
    if (!resumePolling) return;
    if (deviceId == null || deviceId.trim().isEmpty) return;
    final String id = deviceId.trim();
    if (_deviceId != null && _deviceId != id) return;
    _deviceId = _deviceId ?? id;
    if (_timer != null) return;
    _timer = Timer.periodic(interval, (_) => _refreshNow());
    unawaited(
      Future<void>.delayed(const Duration(seconds: 3), () {
        if (_timer != null && _deviceId == id) {
          unawaited(_refreshNow());
        }
      }),
    );
  }

  /// Begins polling for [deviceId]. Safe to call repeatedly.
  void start(String deviceId) {
    if (_deviceId == deviceId && _timer != null) return;
    stop();
    _deviceId = deviceId;
    interval = MemorySafeModeController.instance.diagnosticsPollInterval;
    // #region agent log
    try {
      File(
        '/Users/rogan/Desktop/appDev/devtool/17AppDelete/.cursor/debug-6965a8.log',
      ).writeAsStringSync(
        '${jsonEncode(<String, Object?>{
          'sessionId': '6965a8',
          'hypothesisId': 'H3',
          'location': 'phone_diagnostics.dart:start',
          'message': 'poll_interval',
          'data': <String, Object?>{
            'intervalSec': interval.inSeconds,
            'memorySafe': MemorySafeModeController.instance.active,
          },
          'timestamp': DateTime.now().millisecondsSinceEpoch,
        })}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
    // #endregion
    _refreshNow();
    _timer = Timer.periodic(interval, (_) => _refreshNow());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Forces an immediate refresh outside the timer cycle.
  Future<void> refreshOnce() async {
    await _refreshNow();
  }

  Future<void> _refreshNow() async {
    final id = _deviceId;
    if (id == null || _busy) return;
    if (JobController.instance.hasRunningIosCoreDeviceContention) {
      return;
    }
    _busy = true;
    final List<String> errors = <String>[];
    final List<String> commands = <String>[];
    try {
      final Map<String, dynamic> deviceJson =
          await _run(commands, errors, <String>[
        'devicectl',
        'list',
        'devices',
        '--json-output',
        '-',
      ]);
      final Map<String, dynamic>? matchedDevice =
          _findDevice(deviceJson, id);

      final Map<String, dynamic> processesJson =
          await _run(commands, errors, <String>[
        'devicectl',
        'device',
        'info',
        'processes',
        '--device',
        id,
        '--json-output',
        '-',
      ]);

      final List<RunningProcess> processes =
          _parseProcesses(processesJson, errors);

      final IphoneStorageSnapshot storage =
          await IphoneStorageProbe.fetch(id);

      final snapshot = DiagnosticsSnapshot(
        takenAt: DateTime.now(),
        deviceName: _string(matchedDevice, <String>[
          'deviceProperties',
          'name',
        ]),
        osVersion: _string(matchedDevice, <String>[
          'deviceProperties',
          'osVersionNumber',
        ]),
        modelName: _string(matchedDevice, <String>[
          'hardwareProperties',
          'marketingName',
        ]),
        batteryPercent: _int(matchedDevice, <String>[
          'deviceProperties',
          'estimatedBatteryLevel',
        ]),
        charging: _bool(matchedDevice, <String>[
          'deviceProperties',
          'isCharging',
        ]),
        runningProcesses: processes,
        foregroundProcessName: processes.isEmpty ? null : processes.first.name,
        totalStorageBytes: storage.totalStorageBytes,
        freeStorageBytes: null,
        developerApps: storage.developerApps,
        errors: <String>[...errors, ...storage.errors],
        commandLog: commands,
      );

      _last = snapshot;
      notifyListeners();
    } catch (e, st) {
      errors.add(e.toString());
      await SilentLog.error('phone_diag_refresh', e, stackTrace: st);
      _last = DiagnosticsSnapshot(
        takenAt: DateTime.now(),
        deviceName: _last?.deviceName,
        osVersion: _last?.osVersion,
        modelName: _last?.modelName,
        batteryPercent: _last?.batteryPercent,
        charging: _last?.charging,
        runningProcesses: _last?.runningProcesses ?? const <RunningProcess>[],
        foregroundProcessName: _last?.foregroundProcessName,
        totalStorageBytes: _last?.totalStorageBytes,
        freeStorageBytes: _last?.freeStorageBytes,
        developerApps: _last?.developerApps ?? const <IphoneInstalledDevApp>[],
        errors: errors,
        commandLog: commands,
      );
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  Future<Map<String, dynamic>> _run(
    List<String> commands,
    List<String> errors,
    List<String> args,
  ) async {
    commands.add('xcrun ${args.join(' ')}');
    try {
      final result = await Process.run('xcrun', args);
      if (result.exitCode != 0) {
        errors.add('${args.join(' ')} → exit ${result.exitCode}');
        return const <String, dynamic>{};
      }
      final dynamic parsed = jsonDecode(result.stdout.toString());
      if (parsed is Map<String, dynamic>) return parsed;
      return const <String, dynamic>{};
    } catch (e) {
      errors.add('${args.first} ${args.length > 1 ? args[1] : ''} → $e');
      return const <String, dynamic>{};
    }
  }

  Map<String, dynamic>? _findDevice(
      Map<String, dynamic> json, String identifier) {
    final raw = (json['result']?['devices'] as List<dynamic>?) ?? const [];
    for (final dynamic d in raw) {
      if (d is! Map<String, dynamic>) continue;
      final hardware = d['hardwareProperties'] as Map<String, dynamic>?;
      final id = (d['identifier'] as String?) ??
          (hardware?['udid'] as String?);
      if (id == identifier) return d;
    }
    return null;
  }

  List<RunningProcess> _parseProcesses(
      Map<String, dynamic> json, List<String> errors) {
    final raw =
        (json['result']?['runningProcesses'] as List<dynamic>?) ?? const [];
    final List<RunningProcess> out = <RunningProcess>[];
    for (final dynamic p in raw) {
      if (p is! Map<String, dynamic>) continue;
      final int? pid = (p['processIdentifier'] as num?)?.toInt();
      final String exec = (p['executable'] as String?) ?? '';
      if (pid == null) continue;
      final name = exec.isEmpty ? 'pid $pid' : exec.split('/').last;
      out.add(RunningProcess(pid: pid, name: name, executable: exec));
    }
    out.sort((RunningProcess a, RunningProcess b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  String? _string(Map<String, dynamic>? root, List<String> path) {
    final dynamic v = _walk(root, path);
    return v is String ? v : null;
  }

  int? _int(Map<String, dynamic>? root, List<String> path) {
    final dynamic v = _walk(root, path);
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  bool? _bool(Map<String, dynamic>? root, List<String> path) {
    final dynamic v = _walk(root, path);
    return v is bool ? v : null;
  }

  dynamic _walk(Map<String, dynamic>? root, List<String> path) {
    dynamic current = root;
    for (final key in path) {
      if (current is Map<String, dynamic>) {
        current = current[key];
      } else {
        return null;
      }
    }
    return current;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
