import 'dart:async';

import 'package:flutter/foundation.dart';

import 'build_pressure_gate.dart';
import 'jobs.dart';
import 'silent_log.dart';
import 'system_pressure_probe.dart';

/// Gate before opening Terminal.app — samples RAM once, then **always** opens
/// Terminal (build runs outside Delete Fix; waiting here only blocked the user).
abstract final class TerminalRamGate {
  TerminalRamGate._();

  static const double _minFreeMbToOpen = 450;

  /// Returns false only when [job] was cancelled. Never blocks on low RAM.
  static Future<bool> ensureSafeToLaunchTerminal(
    Job job, {
    bool deployBatchQueue = false,
  }) async {
    if (job.wasCancelled) return false;

    final SystemPressureSnapshot snap = await SystemPressureProbe.sample(
      projectRootForDisk: job.canonicalProjectRoot,
    );
    final BuildPressureVerdictLevel level =
        BuildPressureGate.levelForSnapshot(snap);
    final double free = snap.freeRamMb ?? 0;
    final bool ideal = readyToOpenTerminal(snap);

    if (!ideal) {
      job.appendLine(
        '▌ RAM 여유 ${free.toStringAsFixed(0)} MB · 스왑 '
        '${(snap.swapUsedMb ?? 0).toStringAsFixed(0)} MB) — '
        '**Terminal을 지금 엽니다** (빌드는 Terminal에서 · Delete Fix는 대기하지 않음).',
      );
      if (level == BuildPressureVerdictLevel.block) {
        job.appendLine(
          '   Chrome·다른 Xcode/flutter가 RAM을 쓰고 있을 수 있어요. '
          '진행은 **Terminal 창**을 확인하세요.',
        );
      }
    }

    await SilentLog.info(
      'terminal_ram_gate',
      'launch_immediate ideal=$ideal free=$free swap=${snap.swapUsedMb} '
      'batch=$deployBatchQueue level=${level.name}',
    );
    return true;
  }

  /// True when Delete Fix should not tail Terminal logs into the job drawer.
  static Future<bool> shouldUseLightTerminalHandoff({
    String? projectRoot,
  }) async {
    final SystemPressureSnapshot snap = await SystemPressureProbe.sample(
      projectRootForDisk: projectRoot,
    );
    return snap.likelyToKillIosBuild ||
        (snap.freeRamMb ?? double.infinity) < 900 ||
        BuildPressureGate.levelForSnapshot(snap) !=
            BuildPressureVerdictLevel.ok;
  }

  @visibleForTesting
  static bool readyToOpenTerminal(SystemPressureSnapshot snap) {
    final double free = snap.freeRamMb ?? 0;
    final double swap = snap.swapUsedMb ?? 0;
    if (free < _minFreeMbToOpen) return false;
    if (snap.likelyToKillIosBuild) return false;
    if (BuildPressureGate.levelForSnapshot(snap) ==
        BuildPressureVerdictLevel.block) {
      return false;
    }
    if (free >= 1100) return true;
    if (free >= 650 && swap < 22000) return true;
    return free >= 650 && !snap.likelyToKillIosBuild;
  }

  @Deprecated('Use ensureSafeToLaunchTerminal')
  static Future<void> waitBeforeTerminalLaunch(
    Job job, {
    bool deployBatchQueue = false,
  }) async {
    await ensureSafeToLaunchTerminal(
      job,
      deployBatchQueue: deployBatchQueue,
    );
  }
}
