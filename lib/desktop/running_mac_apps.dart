import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'silent_log.dart';

/// One Mac app currently running, identified by its bundle path.
@immutable
class RunningMacApp {
  const RunningMacApp({
    required this.pid,
    required this.executableName,
    required this.bundlePath,
    required this.commandLine,
  });

  final int pid;

  /// Last segment of the executable, e.g. `focusgate_flutter`.
  final String executableName;

  /// Absolute path to the `.app` bundle (parent of `Contents/MacOS/exec`).
  final String bundlePath;

  /// Full command line as `ps` reported it; useful for debugging weird cases.
  final String commandLine;

  /// Display name = the .app bundle's folder name without extension.
  String get displayName {
    final base = bundlePath.split('/').last;
    return base.endsWith('.app') ? base.substring(0, base.length - 4) : base;
  }
}

/// Polls macOS for running `.app` processes and exposes them as
/// [RunningMacApp]s.
///
/// We use `ps -axww` so we get the full command line (including spaces in the
/// app bundle path), then keep only entries whose path contains
/// `.app/Contents/MacOS/`.
class RunningAppsService extends ChangeNotifier {
  RunningAppsService._();
  static final RunningAppsService instance = RunningAppsService._();

  List<RunningMacApp> _apps = const <RunningMacApp>[];
  DateTime? _lastAt;
  bool _busy = false;
  Timer? _timer;

  List<RunningMacApp> get apps => _apps;
  DateTime? get lastAt => _lastAt;
  bool get busy => _busy;

  /// Begin auto-refresh every [interval]. Safe to call repeatedly.
  void start({Duration interval = const Duration(seconds: 12)}) {
    _timer?.cancel();
    refresh();
    _timer = Timer.periodic(interval, (_) => refresh(silentBusy: true));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Force one refresh outside the timer.
  Future<void> refresh({bool silentBusy = false}) async {
    if (_busy) return;
    _busy = true;
    if (!silentBusy) notifyListeners();
    try {
      final ProcessResult r = await Process.run('ps', <String>[
        '-axww',
        '-o',
        'pid=,command=',
      ]);
      if (r.exitCode != 0) return;
      final List<RunningMacApp> out = _parse(r.stdout.toString());
      final bool changed = !_sameApps(_apps, out);
      _apps = out;
      _lastAt = DateTime.now();
      if (changed || !silentBusy) notifyListeners();
    } catch (e, st) {
      await SilentLog.error('running_apps_refresh', e, stackTrace: st);
    } finally {
      _busy = false;
      if (!silentBusy) notifyListeners();
    }
  }

  bool _sameApps(List<RunningMacApp> a, List<RunningMacApp> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].pid != b[i].pid ||
          a[i].bundlePath != b[i].bundlePath ||
          a[i].executableName != b[i].executableName) {
        return false;
      }
    }
    return true;
  }

  List<RunningMacApp> _parse(String text) {
    const String marker = '.app/Contents/MacOS/';
    final Map<String, RunningMacApp> uniq = <String, RunningMacApp>{};
    for (final String raw in text.split('\n')) {
      final String line = raw.trim();
      if (line.isEmpty) continue;
      // Lines look like "  1234 /path/to/Foo.app/Contents/MacOS/foo --arg".
      final int sp = line.indexOf(' ');
      if (sp <= 0) continue;
      final int? pid = int.tryParse(line.substring(0, sp).trim());
      if (pid == null) continue;
      final String cmd = line.substring(sp + 1).trim();
      final int idx = cmd.indexOf(marker);
      if (idx < 0) continue;

      final String bundlePath = cmd.substring(0, idx + 4); // include `.app`
      // The executable name is everything after the marker until the next
      // space (which would be the start of args).
      final String afterMarker = cmd.substring(idx + marker.length);
      final int argSp = afterMarker.indexOf(' ');
      final String executable = argSp < 0
          ? afterMarker
          : afterMarker.substring(0, argSp);

      // Apps spawn many helper processes (Renderer, GPU, …). Dedup by bundle
      // path so each app appears once. We keep the lowest PID = main.
      final RunningMacApp? existing = uniq[bundlePath];
      if (existing == null || pid < existing.pid) {
        uniq[bundlePath] = RunningMacApp(
          pid: pid,
          executableName: executable,
          bundlePath: bundlePath,
          commandLine: cmd,
        );
      }
    }
    final List<RunningMacApp> list = uniq.values.toList();
    list.sort(
      (RunningMacApp a, RunningMacApp b) =>
          a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
    );
    return list;
  }

  /// SIGTERMs the process. Returns true on success. macOS may keep the parent
  /// app alive if children are still running — that's expected.
  Future<bool> quit(RunningMacApp app) async {
    try {
      // Use `osascript` to ask the app politely first.
      await Process.run('osascript', <String>[
        '-e',
        'tell application "${app.displayName}" to quit',
      ]);
      // Give it a moment, then refresh.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await refresh();
      return true;
    } catch (e, st) {
      await SilentLog.error(
        'running_apps_quit',
        e,
        stackTrace: st,
        context: <String, Object?>{'pid': app.pid, 'name': app.displayName},
      );
      return false;
    }
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
