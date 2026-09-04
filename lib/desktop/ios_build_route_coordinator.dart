import 'dart:async';

import 'package:flutter/material.dart';

import 'app_navigator.dart';
import 'build_routing_prefs.dart';
import 'external_terminal_install_queue.dart';
import 'ios_deploy_device_resolver.dart';
import 'ios_simulator_mode_controller.dart';
import 'build_pressure_gate.dart';
import 'crash_session_tracker.dart';
import 'ios_build_risk_assessment.dart';
import 'ios_build_route_sheet.dart';
import 'job_log_persistence.dart';
import 'jobs.dart';
import 'silent_log.dart';

/// Mac + iPhone entry: route to Terminal or continue in-app build.
enum IosBuildRouteDecision {
  proceedInApp,
  routedToTerminal,
  cancelled,
}

/// iOS/Xcode/Flutter heavy work runs in **Terminal.app** by default so Delete
/// Fix is not jetsam-killed hosting `flutter build` / log tailing.
class IosBuildRouteCoordinator {
  IosBuildRouteCoordinator._();

  static Future<IosBuildRouteDecision> requestBeforeInAppBuild({
    required String projectRoot,
    required String bundleId,
    String? deviceId,
    String? deviceNameHint,
    String? siblingBundleSuffix,
    bool forceRouteSheet = false,
    bool wirelessDeploy = false,
    bool batchDeployQueue = false,
    Job? attachJob,
  }) async {
    final BuildContext? ctx = DeleteFixNavigator.rootKey.currentContext;
    final IosDeployDevicePick? pick = await IosDeployDeviceResolver.resolve(
      liveDeviceId: deviceId,
      projectRoot: projectRoot,
    );
    if (pick == null || pick.deviceId.trim().isEmpty) {
      attachJob?.appendLine(
        IosSimulatorModeController.instance.active
            ? '✗ 시뮬 모드인데 시뮬레이터 ID가 없어요. '
                '오른쪽 **시뮬 모드** 토글을 다시 켜 주세요.'
            : '✗ iPhone CoreDevice UUID를 찾지 못했어요. '
                'USB 연결·잠금 해제 후 iPhone 탭 새로 고침, 또는 한 번 재설치해 '
                '직전 UUID를 저장하세요.',
      );
      return IosBuildRouteDecision.cancelled;
    }
    final String devId = pick.deviceId;
    if (deviceId == null || deviceId.trim().isEmpty) {
      attachJob?.appendLine(
        '▌ 상단 「연결 끊김」과 무관 — **${pick.logLineKo()}** 로 Terminal을 엽니다.',
      );
    }

    final bool terminalOnly = await BuildRoutingPrefs.getTerminalOnlyBuilds();
    final IosBuildRoutePreference pref =
        await BuildRoutingPrefs.getDefaultIosBuildRoute();
    final bool askEvery = await BuildRoutingPrefs.getAskBeforeEveryIosBuild();

    // ── Terminal-only policy (default) ───────────────────────────────────
    if (terminalOnly) {
      attachJob?.appendLine(
        '▌ **Terminal 전용 정책** — Delete Fix 안에서 무거운 빌드를 실행하지 않습니다.',
      );
      final bool ok = await _launchTerminal(
        projectRoot: projectRoot,
        deviceId: devId,
        bundleId: bundleId,
        deviceNameHint: deviceNameHint,
        siblingBundleSuffix: siblingBundleSuffix,
        attachJob: attachJob,
        deployBatchQueue: batchDeployQueue,
      );
      return ok
          ? IosBuildRouteDecision.routedToTerminal
          : IosBuildRouteDecision.cancelled;
    }

    // ── Terminal-first (default) ─────────────────────────────────────────
    if (pref != IosBuildRoutePreference.inApp) {
      if (batchDeployQueue) {
        attachJob?.appendLine(
          '▌ 배포 대기열: **Terminal**에서만 빌드·설치합니다 '
          '(Delete Fix 안에서 flutter/xcodebuild 안 함).',
        );
      } else {
        attachJob?.appendLine(
          '▌ iPhone 빌드는 **Terminal**에서 실행합니다 '
          '(Delete Fix 안 무거운 콘솔 안 함 · 더보기에서 「앱 안」만 예외).',
        );
      }

      final IosBuildRiskAssessment risk = await IosBuildRiskAssessment.evaluate(
        projectRoot,
        wirelessTransport: wirelessDeploy,
      );

      final bool shouldShowSheet = forceRouteSheet ||
          askEvery ||
          (pref == IosBuildRoutePreference.ask &&
              (risk.likelyGuiCrash || risk.commaPath));

      if (shouldShowSheet && ctx != null && ctx.mounted) {
        final IosBuildRouteSheetResult? pick = await showIosBuildRouteSheet(
          context: ctx,
          risk: risk,
          projectRoot: projectRoot,
          bundleId: bundleId,
          coreDeviceUuid: devId,
          deviceNameHint: deviceNameHint,
        );
        switch (pick) {
          case IosBuildRouteSheetResult.launchTerminal:
          case IosBuildRouteSheetResult.copyCommandsOnly:
            break;
          case IosBuildRouteSheetResult.proceedInApp:
            attachJob?.appendLine(
              '▌ 사용자가 「앱 안 빌드」를 선택했습니다 — 무거운 빌드를 Delete Fix에서 실행합니다.',
            );
            return _proceedInAppOnly(
              projectRoot: projectRoot,
              bundleId: bundleId,
              deviceId: devId,
              deviceNameHint: deviceNameHint,
              siblingBundleSuffix: siblingBundleSuffix,
              wirelessDeploy: wirelessDeploy,
              attachJob: attachJob,
            );
          case IosBuildRouteSheetResult.cancelled:
          case null:
            return IosBuildRouteDecision.cancelled;
        }
      }

      final bool ok = await _launchTerminal(
        projectRoot: projectRoot,
        deviceId: devId,
        bundleId: bundleId,
        deviceNameHint: deviceNameHint,
        siblingBundleSuffix: siblingBundleSuffix,
        attachJob: attachJob,
        deployBatchQueue: batchDeployQueue,
      );
      return ok
          ? IosBuildRouteDecision.routedToTerminal
          : IosBuildRouteDecision.cancelled;
    }

    // ── Explicit in-app only (설정에서 「앱 안」) ─────────────────────────
    return _proceedInAppOnly(
      projectRoot: projectRoot,
      bundleId: bundleId,
      deviceId: devId,
      deviceNameHint: deviceNameHint,
      siblingBundleSuffix: siblingBundleSuffix,
      wirelessDeploy: wirelessDeploy,
      forceRouteSheet: forceRouteSheet,
      attachJob: attachJob,
    );
  }

  static Future<IosBuildRouteDecision> _proceedInAppOnly({
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    String? deviceNameHint,
    String? siblingBundleSuffix,
    bool wirelessDeploy = false,
    bool forceRouteSheet = false,
    Job? attachJob,
  }) async {
    final BuildContext? ctx = DeleteFixNavigator.rootKey.currentContext;

    if (!await BuildPressureGate.ensureCanProceed(
      kind: BuildPressureWorkKind.iosInApp,
      projectRoot: projectRoot,
    )) {
      attachJob?.appendLine(
        '✗ RAM 차단 — 앱 안 빌드를 시작하지 않습니다. '
        '더보기 → iOS 빌드 경로를 **Terminal**로 바꾸거나 RAM을 확보하세요.',
      );
      return IosBuildRouteDecision.cancelled;
    }

    final IosBuildRiskAssessment risk = await IosBuildRiskAssessment.evaluate(
      projectRoot,
      wirelessTransport: wirelessDeploy,
    );
    final bool askEvery = await BuildRoutingPrefs.getAskBeforeEveryIosBuild();
    final bool shouldShowSheet = forceRouteSheet ||
        (wirelessDeploy && risk.wirelessTransport) ||
        askEvery ||
        risk.likelyGuiCrash ||
        risk.commaPath;

    if (shouldShowSheet && ctx != null && ctx.mounted) {
      final IosBuildRouteSheetResult? pick = await showIosBuildRouteSheet(
        context: ctx,
        risk: risk,
        projectRoot: projectRoot,
        bundleId: bundleId,
        coreDeviceUuid: deviceId,
        deviceNameHint: deviceNameHint,
      );
      switch (pick) {
        case IosBuildRouteSheetResult.launchTerminal:
          final bool ok = await _launchTerminal(
            projectRoot: projectRoot,
            deviceId: deviceId,
            bundleId: bundleId,
            deviceNameHint: deviceNameHint,
            siblingBundleSuffix: siblingBundleSuffix,
            attachJob: attachJob,
          );
          return ok
              ? IosBuildRouteDecision.routedToTerminal
              : IosBuildRouteDecision.cancelled;
        case IosBuildRouteSheetResult.proceedInApp:
          break;
        case IosBuildRouteSheetResult.copyCommandsOnly:
        case IosBuildRouteSheetResult.cancelled:
        case null:
          return IosBuildRouteDecision.cancelled;
      }
    }

    attachJob?.appendLine(
      '▌ **앱 안** flutter build ios — RAM·동시 빌드에 주의하세요.',
    );
    return IosBuildRouteDecision.proceedInApp;
  }

  static Future<bool> launchTerminalOnly({
    required String projectRoot,
    required String bundleId,
    String? deviceId,
    String? deviceNameHint,
    String? siblingBundleSuffix,
    String? productNameHint,
    Job? attachJob,
    bool deployBatchQueue = false,
    Future<void> Function()? onCopyTerminalRecipe,
    Future<void> Function()? onCopySiblingTerminalRecipe,
  }) async {
    final IosDeployDevicePick? pick = await IosDeployDeviceResolver.resolve(
      liveDeviceId: deviceId,
      projectRoot: projectRoot,
    );
    if (pick == null || pick.deviceId.trim().isEmpty) {
      attachJob?.appendLine(
        '✗ Terminal용 iPhone UUID 없음 — 직전 연결값·devicectl 목록 모두 비었습니다.',
      );
      return false;
    }
    final String devId = pick.deviceId;
    if (deviceId == null || deviceId.trim().isEmpty) {
      attachJob?.appendLine(
        '▌ 연결 끊김 표시여도 **${pick.logLineKo()}** 로 Terminal 대기열에 넣습니다.',
      );
    }
    if (!await BuildPressureGate.ensureCanProceed(
      kind: BuildPressureWorkKind.iosTerminalHosted,
      projectRoot: projectRoot,
      onCopyTerminalRecipe: onCopyTerminalRecipe,
      onCopySiblingTerminalRecipe: onCopySiblingTerminalRecipe,
    )) {
      attachJob?.appendLine(
        '✗ RAM이 너무 낮아 Terminal 대기열에 넣지 못했어요. '
        '다른 앱을 닫은 뒤 다시 시도하세요.',
      );
      return false;
    }
    return _launchTerminal(
      projectRoot: projectRoot,
      deviceId: devId,
      bundleId: bundleId,
      deviceNameHint: deviceNameHint,
      siblingBundleSuffix: siblingBundleSuffix,
      productNameHint: productNameHint,
      attachJob: attachJob,
      deployBatchQueue: deployBatchQueue,
    );
  }

  static Future<void> _persistJobLogForTerminal(Job? job) async {
    if (job == null) return;
    try {
      await JobLogPersistence.beginJob(
        jobId: job.id,
        title: job.title,
        subtitle: job.subtitle,
        phase: 'ios_terminal',
        projectPath: job.canonicalProjectRoot,
      );
      if (job.log.isNotEmpty) {
        await JobLogPersistence.flushNow(List<String>.from(job.log));
      }
    } catch (_) {}
  }

  static Future<bool> _launchTerminal({
    required String projectRoot,
    required String deviceId,
    required String bundleId,
    String? deviceNameHint,
    String? siblingBundleSuffix,
    String? productNameHint,
    Job? attachJob,
    bool deployBatchQueue = false,
  }) async {
    if (!await BuildPressureGate.ensureCanProceed(
      kind: BuildPressureWorkKind.iosTerminalHosted,
      projectRoot: projectRoot,
      batchDeployQueue: deployBatchQueue,
    )) {
      attachJob?.appendLine(
        '✗ RAM이 너무 낮아 Terminal 대기열에 넣지 않았어요. '
        'Chrome·다른 빌드를 닫고 여유 RAM이 1 GB 이상일 때 다시 시도하세요.',
      );
      return false;
    }

    await _persistJobLogForTerminal(attachJob);
    if (attachJob != null) {
      unawaited(
        CrashSessionTracker.instance.heartbeat(
          phase: 'ios_terminal',
          jobTitle: attachJob.title,
          jobSubtitle: attachJob.subtitle,
          projectPath: projectRoot,
          deviceId: deviceId,
          bundleId: bundleId,
        ),
      );
    }

    final String? suffix = siblingBundleSuffix ??
        await BuildRoutingPrefs.getSiblingBundleSuffix();
    await SilentLog.info(
      'ios_build_route',
      'terminal_launch project=${projectRoot.split('/').last}',
    );
    final bool ok = await ExternalTerminalInstallQueue.enqueue(
      projectRoot: projectRoot,
      deviceId: deviceId,
      bundleId: bundleId,
      deviceNameHint: deviceNameHint,
      siblingBundleSuffix: suffix,
      productNameHint: productNameHint,
      attachJob: attachJob,
      deployBatchQueue: deployBatchQueue,
    );

    if (attachJob != null && attachJob.log.isNotEmpty) {
      unawaited(
        JobLogPersistence.flushNow(List<String>.from(attachJob.log)),
      );
    }

    final BuildContext? ctx = DeleteFixNavigator.rootKey.currentContext;
    if (ctx != null && ctx.mounted) {
      final int q = ExternalTerminalInstallQueue.instance.pendingCount;
      final bool busy = ExternalTerminalInstallQueue.instance.isBusy;
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 8),
          content: Text(
            ok
                ? (deployBatchQueue && (q > 0 || busy)
                    ? '▌ Terminal 대기열에 넣었어요 ($q개 대기). '
                        '작업 서랍에서 노란 ⏸ 로 순서를 확인하세요.'
                    : '▌ Terminal 빌드·설치를 시작했어요. '
                        '작업 서랍에서 진행을 확인하세요.')
                : '▌ Terminal을 시작하지 못했어요. '
                    '「터미널 명령만 복사」를 사용해 주세요.',
          ),
        ),
      );
    }
    return ok;
  }
}
