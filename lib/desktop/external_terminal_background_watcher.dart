import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'app_activity_console.dart';
import 'external_terminal_live_state.dart';
import 'external_terminal_log_mirror.dart';
import 'jobs.dart';
import 'terminal_phase_progress.dart';

/// Tails `term_build_*.log` under Delete Fix cache so **direct** Terminal runs
/// (user pasted `exec bash …`) still mirror into the app console + job drawer.
abstract final class ExternalTerminalBackgroundWatcher {
  ExternalTerminalBackgroundWatcher._();

  static Timer? _timer;
  static final Map<String, _WatchState> _watches = <String, _WatchState>{};
  static bool _running = false;
  static bool _pollBusy = false;
  static const Duration _activePollInterval = Duration(milliseconds: 1500);
  static const Duration _idlePollInterval = Duration(seconds: 12);

  static String get _cacheDir {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Caches/dev.rogan.deletefix';
  }

  static void start() {
    if (!Platform.isMacOS) return;
    if (_running) return;
    _running = true;
    _scheduleNext(Duration.zero);
  }

  static void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  static void _scheduleNext(Duration delay) {
    if (!_running) return;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(_pollAndSchedule()));
  }

  static Future<void> _pollAndSchedule() async {
    if (_pollBusy) {
      _scheduleNext(_activePollInterval);
      return;
    }
    _pollBusy = true;
    try {
      final bool active = await _poll();
      _scheduleNext(active ? _activePollInterval : _idlePollInterval);
    } finally {
      _pollBusy = false;
    }
  }

  static Future<bool> _poll() async {
    final Directory dir = Directory(_cacheDir);
    if (!await dir.exists()) return false;

    final DateTime staleCutoff = DateTime.now().subtract(
      const Duration(hours: 3),
    );
    var anyActive = false;

    await for (final FileSystemEntity e in dir.list()) {
      if (e is! File) continue;
      final String name = e.uri.pathSegments.last;
      if (!name.startsWith('term_build_') || !name.endsWith('.log')) continue;

      final DateTime mod = await e.lastModified();
      if (mod.isBefore(staleCutoff)) continue;
      final bool completed = await _hasCurrentResult(e, mod);

      final String projectLabel = name
          .replaceFirst('term_build_', '')
          .replaceFirst('.log', '')
          .replaceFirst(RegExp(r'__dfRun_[0-9]+$'), '');
      final _WatchState state = _watches.putIfAbsent(
        e.path,
        () => _WatchState(projectLabel: projectLabel),
      );

      final List<String> newLines = await _readNewLines(e.path, state);
      if (completed) {
        if (newLines.isNotEmpty) {
          for (final String line in newLines) {
            if (_shouldMirrorToConsole(line)) {
              AppActivityConsole.instance.log(line, tag: 'Terminal↺');
            }
          }
          final Job? job = _findRunningJobForProject(projectLabel);
          if (job != null) {
            ExternalTerminalLogMirror.mirrorLines(
              job,
              newLines,
              terminalLogPath: e.path,
            );
          }
        }
        continue;
      }
      if (newLines.isEmpty) {
        if (mod.isAfter(DateTime.now().subtract(const Duration(minutes: 45)))) {
          anyActive = true;
        }
        continue;
      }

      anyActive = true;
      ExternalTerminalLiveState.instance.ingestLines(
        projectLabel: projectLabel,
        logPath: e.path,
        lines: newLines,
      );

      for (final String line in newLines) {
        if (_shouldMirrorToConsole(line)) {
          AppActivityConsole.instance.log(line, tag: 'Terminal↺');
        }
      }

      final Job? job = _findRunningJobForProject(projectLabel);
      if (job != null) {
        ExternalTerminalLogMirror.mirrorLines(
          job,
          newLines,
          terminalLogPath: e.path,
        );
      } else {
        for (final String line in newLines) {
          final TerminalPhaseProgressSnapshot? snap =
              TerminalPhaseProgress.tryParseLine(line);
          if (snap == null) continue;
          final Job? running = JobController.instance.jobs
              .cast<Job?>()
              .firstWhere(
                (Job? j) => j != null && j.isRunning,
                orElse: () => null,
              );
          running?.setTerminalProgress(
            donePercent: snap.donePercent,
            remainingPercent: snap.remainingPercent,
            label: snap.label,
          );
          running?.setExternalTerminalMonitor(
            active: true,
            phase: snap.phaseSummary,
          );
        }
      }
    }

    if (!anyActive) ExternalTerminalLiveState.instance.markIdle();
    return anyActive;
  }

  static Future<bool> _hasCurrentResult(File log, DateTime logModified) async {
    final String resultPath = log.path.replaceFirst(
      RegExp(r'\.log$'),
      '.result',
    );
    final File result = File(resultPath);
    if (!await result.exists()) return false;
    try {
      final String value = (await result.readAsString()).trim();
      if (value != 'success' && value != 'failed') return false;
      return !(await result.lastModified()).isBefore(logModified);
    } catch (_) {
      return false;
    }
  }

  static bool _shouldMirrorToConsole(String line) {
    if (line.contains(TerminalPhaseProgress.linePrefix)) return true;
    if (line.contains('▌')) return true;
    if (line.contains('✓') || line.contains('✗')) return true;
    if (line.contains('BUILD FAILED') || line.contains('BUILD SUCCEEDED')) {
      return true;
    }
    if (line.contains('Built build/ios') || line.contains('Running Xcode')) {
      return true;
    }
    if (line.contains('devicectl')) return true;
    return false;
  }

  static Job? _findRunningJobForProject(String projectLabel) {
    for (final Job j in JobController.instance.jobs) {
      if (!j.isRunning) continue;
      if (j.subtitle.split('/').last == projectLabel) return j;
      if (j.subtitle.contains('/$projectLabel')) return j;
    }
    return null;
  }

  static Future<List<String>> _readNewLines(
    String path,
    _WatchState state,
  ) async {
    final File file = File(path);
    if (!await file.exists()) return <String>[];
    final int size = await file.length();
    if (size <= state.offset) {
      if (size < state.offset) state.offset = 0;
      return <String>[];
    }
    final RandomAccessFile raf = await file.open();
    try {
      await raf.setPosition(state.offset);
      final List<int> bytes = await raf.read(size - state.offset);
      state.offset = size;
      final String chunk = utf8.decode(bytes, allowMalformed: true);
      return chunk
          .split('\n')
          .map((String s) => s.trimRight())
          .where((String s) => s.isNotEmpty)
          .toList();
    } finally {
      await raf.close();
    }
  }
}

class _WatchState {
  _WatchState({required this.projectLabel});

  final String projectLabel;
  int offset = 0;
}
