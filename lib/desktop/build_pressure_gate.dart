import 'dart:async';

import 'package:flutter/material.dart';

import 'app_navigator.dart';
import 'build_pressure_block_dialog.dart';
import 'build_routing_prefs.dart';
import 'crash_session_tracker.dart';
import 'memory_safe_mode.dart';
import 'silent_log.dart';
import 'system_pressure_probe.dart';

/// What the user is trying to start (for tailored copy).
enum BuildPressureWorkKind {
  iosInApp,
  iosTerminalHosted,
  androidInApp,
  androidTerminalHosted,
  macBuild,
}

enum BuildPressureVerdictLevel { ok, caution, block }

/// Result of a Mac RAM/swap probe before heavy work.
class BuildPressureVerdict {
  const BuildPressureVerdict({
    required this.level,
    required this.snap,
    required this.matchesRecentLowRamCrash,
    required this.headlineKo,
    required this.detailLinesKo,
  });

  final BuildPressureVerdictLevel level;
  final SystemPressureSnapshot snap;
  final bool matchesRecentLowRamCrash;
  final String headlineKo;
  final List<String> detailLinesKo;

  bool get blocksProceed => level == BuildPressureVerdictLevel.block;
}

/// Prevents Delete Fix from being jetsam-killed during builds when RAM is
/// critically low (see crash reports with ~60–80 MB free + 20 GB swap).
abstract final class BuildPressureGate {
  BuildPressureGate._();

  static const double _blockFreeMb = 450;
  static const double _blockFreeWithHeavySwapMb = 700;
  static const double _heavySwapMb = 10000;

  /// Sample RAM and classify risk.
  static Future<BuildPressureVerdict> assess({
    String? projectRoot,
  }) async {
    final SystemPressureSnapshot snap = await SystemPressureProbe.sample(
      projectRootForDisk: projectRoot,
    );
    await MemorySafeModeController.instance.applyAutoFromRamProbe(
      snap,
      reason: 'build_pressure_gate',
    );

    final bool recentCrash = _pendingCrashLooksLikeLowRam();
    final BuildPressureVerdictLevel level = _classify(snap);
    final List<String> details = _detailLines(snap, recentCrash);

    await SilentLog.info(
      'build_pressure_gate',
      'level=${level.name} ram=${snap.freeRamMb} swap=${snap.swapUsedMb} '
      'recentCrash=$recentCrash',
    );

    return BuildPressureVerdict(
      level: level,
      snap: snap,
      matchesRecentLowRamCrash: recentCrash,
      headlineKo: _headline(level, recentCrash),
      detailLinesKo: details,
    );
  }

  /// True when RAM/swap says in-app build is risky — prefer Terminal routing.
  ///
  /// **배포 대기열** (`batchDeployQueue`): `caution`(스왑만 큼·여유 RAM 수 GB)이어도
  /// false — 앱 안 재설치를 먼저 시도. `block`일 때만 true.
  static Future<bool> shouldPreferTerminalRoute({
    String? projectRoot,
    bool batchDeployQueue = false,
  }) async {
    final BuildPressureVerdict v = await assess(projectRoot: projectRoot);
    if (batchDeployQueue) {
      return v.blocksProceed;
    }
    final bool auto = await BuildRoutingPrefs.getAutoTerminalOnPressure();
    if (!auto) return false;
    return v.level != BuildPressureVerdictLevel.ok;
  }

  /// Returns true only if the user may start [kind] (in-app or hosted Terminal).
  ///
  /// When [BuildRoutingPrefs.getAutoTerminalOnPressure] is on (default) or
  /// [batchDeployQueue] is true, **no blocking dialog** — Terminal-hosted work
  /// proceeds (queue waits for RAM); in-app kinds return false so callers route
  /// to Terminal instead.
  static Future<bool> ensureCanProceed({
    required BuildPressureWorkKind kind,
    String? projectRoot,
    Future<void> Function()? onCopyTerminalRecipe,
    Future<void> Function()? onCopySiblingTerminalRecipe,
    bool batchDeployQueue = false,
  }) async {
    final BuildPressureVerdict v = await assess(projectRoot: projectRoot);
    if (v.level == BuildPressureVerdictLevel.ok) return true;

    final bool auto = await BuildRoutingPrefs.getAutoTerminalOnPressure();
    if (v.blocksProceed) {
      final bool terminalHostedKind =
          kind == BuildPressureWorkKind.iosTerminalHosted ||
          kind == BuildPressureWorkKind.androidTerminalHosted;
      if (terminalHostedKind) {
        await SilentLog.info(
          'build_pressure_gate',
          'allow_terminal_hosted_even_block level=${v.level.name} '
              'ram=${v.snap.freeRamMb} kind=${kind.name} batch=$batchDeployQueue',
        );
        return true;
      }
      await SilentLog.info(
        'build_pressure_gate',
        'deny_non_terminal_kind level=block ram=${v.snap.freeRamMb} '
            'kind=${kind.name} batch=$batchDeployQueue',
      );
      return false;
    }

    if (batchDeployQueue) {
      switch (kind) {
        case BuildPressureWorkKind.iosTerminalHosted:
        case BuildPressureWorkKind.androidTerminalHosted:
          await SilentLog.info(
            'build_pressure_gate',
            'batch_allow_terminal_hosted level=${v.level.name} '
            'ram=${v.snap.freeRamMb}',
          );
          return true;
        case BuildPressureWorkKind.iosInApp:
        case BuildPressureWorkKind.androidInApp:
        case BuildPressureWorkKind.macBuild:
          if (v.blocksProceed) {
            await SilentLog.info(
              'build_pressure_gate',
              'batch_deny_in_app_block level=${v.level.name} '
              'ram=${v.snap.freeRamMb}',
            );
            return false;
          }
          await SilentLog.info(
            'build_pressure_gate',
            'batch_allow_in_app_first level=${v.level.name} '
            'ram=${v.snap.freeRamMb}',
          );
          return true;
      }
    }
    if (auto) {
      switch (kind) {
        case BuildPressureWorkKind.iosTerminalHosted:
        case BuildPressureWorkKind.androidTerminalHosted:
          if (v.blocksProceed) {
            return false;
          }
          await SilentLog.info(
            'build_pressure_gate',
            'auto_allow_terminal_hosted level=${v.level.name} '
            'ram=${v.snap.freeRamMb}',
          );
          return true;
        case BuildPressureWorkKind.iosInApp:
        case BuildPressureWorkKind.androidInApp:
        case BuildPressureWorkKind.macBuild:
          await SilentLog.info(
            'build_pressure_gate',
            'auto_deny_in_app_use_terminal level=${v.level.name} '
            'kind=${kind.name}',
          );
          return false;
      }
    }

    final BuildContext? ctx = DeleteFixNavigator.rootKey.currentContext;
    if (ctx == null || !ctx.mounted) {
      return v.level == BuildPressureVerdictLevel.caution;
    }

    final BuildPressureDialogResult? pick = await showBuildPressureBlockDialog(
      context: ctx,
      kind: kind,
      verdict: v,
      onCopyTerminalRecipe: onCopyTerminalRecipe,
      onCopySiblingTerminalRecipe: onCopySiblingTerminalRecipe,
    );

    if (pick == BuildPressureDialogResult.recheckAndProceed) {
      final BuildPressureVerdict v2 = await assess(projectRoot: projectRoot);
      if (v2.level == BuildPressureVerdictLevel.ok) return true;
      if (v2.level == BuildPressureVerdictLevel.caution) {
        final BuildPressureDialogResult? pick2 =
            await showBuildPressureBlockDialog(
          context: ctx,
          kind: kind,
          verdict: v2,
          onCopyTerminalRecipe: onCopyTerminalRecipe,
          onCopySiblingTerminalRecipe: onCopySiblingTerminalRecipe,
        );
        return pick2 == BuildPressureDialogResult.proceedAnyway;
      }
      return false;
    }
    if (pick == BuildPressureDialogResult.proceedAnyway) {
      return v.level == BuildPressureVerdictLevel.caution;
    }
    return false;
  }

  /// RAM/swap classification for a snapshot (same thresholds as [assess]).
  static BuildPressureVerdictLevel levelForSnapshot(
    SystemPressureSnapshot snap,
  ) =>
      _classify(snap);

  /// Unit tests only — mirrors [levelForSnapshot].
  @visibleForTesting
  static BuildPressureVerdictLevel classifyForTest(
    SystemPressureSnapshot snap,
  ) =>
      levelForSnapshot(snap);

  static BuildPressureVerdictLevel _classify(SystemPressureSnapshot snap) {
    final double free = snap.freeRamMb ?? double.infinity;
    final double swap = snap.swapUsedMb ?? 0;

    if (free < 200) return BuildPressureVerdictLevel.block;
    if (snap.memPressureLevel == MemoryPressureLevel.critical && free < 500) {
      return BuildPressureVerdictLevel.block;
    }
    if (free < _blockFreeMb && swap > _heavySwapMb) {
      return BuildPressureVerdictLevel.block;
    }
    if (free < _blockFreeWithHeavySwapMb && swap > 15000) {
      return BuildPressureVerdictLevel.block;
    }
    if (snap.likelyToKillIosBuild && free < 350) {
      return BuildPressureVerdictLevel.block;
    }

    if (snap.shouldPromptUserBeforeHeavyIosBuild ||
        free < 900 ||
        swap > 12000) {
      return BuildPressureVerdictLevel.caution;
    }
    return BuildPressureVerdictLevel.ok;
  }

  static bool _pendingCrashLooksLikeLowRam() {
    final Map<String, dynamic>? crash =
        CrashSessionTracker.instance.pendingCrashReport;
    if (crash == null) return false;
    final String? phase = crash['phase'] as String?;
    final bool buildPhase = phase == 'ios_rebuild' ||
        phase == 'ios_build' ||
        phase == 'ios_terminal' ||
        phase == 'android_apk' ||
        phase == 'android_terminal';
    if (!buildPhase) return false;
    return true;
  }

  static String _headline(
    BuildPressureVerdictLevel level,
    bool recentCrash,
  ) {
    if (level == BuildPressureVerdictLevel.block) {
      if (recentCrash) {
        return '지난 실행이 RAM 부족으로 강제 종료됐어요 — '
            '같은 조건이면 Delete Fix가 다시 꺼질 수 있어요';
      }
      return 'RAM이 너무 낮아요 — 지금 빌드하면 Delete Fix가 강제 종료될 수 있어요';
    }
    return 'Mac 메모리가 빡빡해요 — 빌드 전에 확인하세요';
  }

  static List<String> _detailLines(
    SystemPressureSnapshot snap,
    bool recentCrash,
  ) {
    final List<String> out = <String>[
      snap.humanSummaryKo(),
      if (recentCrash)
        '▌ 이전 크래시 리포트와 같은 패턴입니다. '
        'Delete Fix가 Terminal 로그를 읽는 동안에도 메모리를 씁니다.',
      '▌ **터미널 명령만 복사**해서 Terminal.app에서 직접 실행하면 '
      'Delete Fix를 닫은 채로 빌드할 수 있어요 (가장 안전).',
      '▌ Chrome·Xcode·시뮬레이터 등을 닫고 RAM이 **1 GB 이상** '
      '여유로워진 뒤 「RAM 다시 확인」을 누르세요.',
    ];
  if (snap.buildProcesses.isNotEmpty) {
      out.add(
        '▌ 다른 빌드 프로세스 ${snap.buildProcesses.length}개 실행 중 — '
        '끝날 때까지 기다리는 것이 좋아요.',
      );
    }
    return out;
  }
}
