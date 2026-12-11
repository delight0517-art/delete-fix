import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'crash_session_tracker.dart';
import 'failure_log_store.dart';
import 'ios_rebuild_survival.dart';
import 'memory_safe_mode.dart';
import 'silent_log.dart';
import 'system_pressure_probe.dart';

/// Auto-resumes an interrupted iPhone reinstall after Delete Fix is killed
/// during `ios_rebuild` (typically macOS jetsam under build-time RAM pressure).
///
/// Boot flow:
///   crash detected → [IosRebuildSurvival.applyBootRecovery] sets pendingResume
///   → diagnosis-first crash sheet shows root-cause classification; the user
///     taps Resume (which calls [IosRebuildAutoResume.manualResume]) — we
///     never auto-fire a heavy rebuild on boot.
class IosRebuildAutoResume {
  IosRebuildAutoResume._();

  static const int _maxAttemptsInWindow = 3;
  static const Duration _budgetWindow = Duration(minutes: 10);
  static const Duration _cleanRunGracePeriod = Duration(seconds: 60);

  static String get _statePath {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/Delete Fix/auto_resume_state.json';
  }

  static Timer? _cleanRunTimer;
  static bool _bootSettled = false;

  /// Auto-fire is **disabled by default.** A previous version blindly re-ran
  /// the rebuild on every boot, which loops forever when the kill cause is
  /// still present (memory pressure, etc.). The replacement: show the
  /// manual / diagnosis-first crash sheet and let the user (or the
  /// preflight) decide. This function is kept so existing call sites can ask
  /// "did anything take over?" — it always returns false.
  ///
  /// To re-enable: gate the resume on a `SystemPressureProbe.safeForIosBuild`
  /// signal and require the budget to be untouched in the last 30 min.
  static Future<bool> tryAutoResume() async {
    final IosRebuildResumeContext? ctx = IosRebuildSurvival.pendingResume;
    if (ctx == null) return false;
    await SilentLog.info(
      'ios_rebuild_auto_resume',
      'deferred_to_manual_sheet project=${ctx.projectRoot.split('/').last}',
    );
    return false;
  }

  /// Manual one-tap from the crash sheet — runs the same retry-budget guard
  /// but never fires on its own. Returns true if the resume actually started.
  static Future<bool> manualResume() async {
    final IosRebuildResumeContext? ctx = IosRebuildSurvival.pendingResume;
    if (ctx == null) return false;
    final _BudgetState budget = await _loadBudget();
    if (!budget.hasRoom) {
      await SilentLog.info(
        'ios_rebuild_auto_resume',
        'manual_resume_blocked_by_budget attempts=${budget.recentCount} '
            'window=${_budgetWindow.inMinutes}m',
      );
      return false;
    }

    // RAM gate: the most common pattern is the user tapping Resume the moment
    // the app relaunches — before the system has flushed swap from the
    // previous build run. If we fire immediately into another build under
    // the same memory conditions that just killed us, we get killed again in
    // seconds. Sample pressure first and abort with a clear reason if unsafe.
    final SystemPressureSnapshot ram = await SystemPressureProbe.sample(
      projectRootForDisk: ctx.projectRoot,
    );
    await MemorySafeModeController.instance.applyAutoFromRamProbe(
      ram,
      reason: 'pre_ios_resume',
    );
    if (ram.likelyToKillIosBuild) {
      await SilentLog.info(
        'ios_rebuild_auto_resume',
        'manual_resume_blocked_low_ram ram=${ram.freeRamMb} '
            'swap=${ram.swapUsedMb} press=${ram.memPressureLevel?.label}',
      );
      return false; // caller shows "시도할 수 없어요" snackbar
    }

    await _recordAttempt(ctx.projectRoot);
    IosRebuildSurvival.clearPendingResume();
    CrashSessionTracker.instance.clearPendingCrashReport();
    unawaited(FailureLogStore.instance.resolveIosRebuildKillNoise());
    await SilentLog.info(
      'ios_rebuild_auto_resume',
      'manual_resume_firing project=${ctx.projectRoot.split('/').last} '
          'bundle=${ctx.bundleId} device=${ctx.deviceId}',
    );
    unawaited(IosRebuildSurvival.resumeInterruptedReinstall(ctx));
    return true;
  }

  /// Begin watching for a "clean run" signal — after [_cleanRunGracePeriod] of
  /// no new crash, reset the retry budget. Call once from app boot.
  static void armCleanRunReset() {
    if (_bootSettled) return;
    _cleanRunTimer?.cancel();
    _cleanRunTimer = Timer(_cleanRunGracePeriod, () async {
      _bootSettled = true;
      await _resetBudget();
      await SilentLog.info(
        'ios_rebuild_auto_resume',
        'clean_run_observed budget_reset',
      );
    });
  }

  static Future<_BudgetState> _loadBudget() async {
    final File f = File(_statePath);
    if (!await f.exists()) return _BudgetState(<DateTime>[]);
    try {
      final Object? decoded = jsonDecode(await f.readAsString());
      if (decoded is! Map<String, dynamic>) return _BudgetState(<DateTime>[]);
      final List<dynamic> raw =
          (decoded['attempts'] as List<dynamic>?) ?? const <dynamic>[];
      final DateTime cutoff = DateTime.now().subtract(_budgetWindow);
      final List<DateTime> attempts = raw
          .whereType<String>()
          .map((String s) => DateTime.tryParse(s))
          .whereType<DateTime>()
          .where((DateTime d) => d.isAfter(cutoff))
          .toList();
      return _BudgetState(attempts);
    } catch (_) {
      return _BudgetState(<DateTime>[]);
    }
  }

  static Future<void> _recordAttempt(String projectRoot) async {
    final _BudgetState budget = await _loadBudget();
    final List<DateTime> next = <DateTime>[
      ...budget.recentAttempts,
      DateTime.now(),
    ];
    await _writeState(<String, Object?>{
      'attempts': next.map((DateTime d) => d.toIso8601String()).toList(),
      'lastProject': projectRoot,
    });
  }

  static Future<void> _resetBudget() async {
    await _writeState(<String, Object?>{
      'attempts': <String>[],
    });
  }

  static Future<void> _writeState(Map<String, Object?> data) async {
    final File f = File(_statePath);
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(data));
    } catch (_) {
      // Non-fatal: state file just won't persist across this boot.
    }
  }
}

class _BudgetState {
  _BudgetState(this.recentAttempts);
  final List<DateTime> recentAttempts;
  int get recentCount => recentAttempts.length;
  bool get hasRoom => recentCount < IosRebuildAutoResume._maxAttemptsInWindow;
}
