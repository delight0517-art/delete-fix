import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app_navigator.dart';
import 'build_pressure_gate.dart';
import 'build_routing_prefs.dart';
import 'device_connection_monitor.dart';
import 'external_terminal_install_queue.dart';
import 'external_terminal_runner.dart';
import 'ios_project_path_risk.dart';
import 'memory_safe_mode.dart';
import 'silent_log.dart';
import 'system_pressure_probe.dart';
import 'ui_nag_prefs.dart';

/// Sample RAM, auto-enable memory-safe mode when tight, and optionally show a
/// Mac-style precaution dialog before `flutter build ios` / xcodebuild.
///
/// **Cannot** prevent macOS from SIGKILL-ing the GUI — only reduces in-app
/// load and asks the user to free RAM first.
/// Returns true → proceed with in-app build.
/// Returns false → abort; Terminal may have been auto-launched as a side-effect.
Future<bool> iosBuildMemoryPrecheckOrProceed(
  String projectRoot, {
  /// Passed through to Terminal auto-launch when the gate hard-blocks.
  String? bundleId,
  String? deviceId,
  String? deviceNameHint,
  String? siblingBundleSuffix,
  bool preferTerminalWhenWireless = false,
  bool batchDeployQueue = false,
}) async {
  final BuildContext? ctx = DeleteFixNavigator.rootKey.currentContext;
  if (ctx == null || !ctx.mounted) return true;

  final SystemPressureSnapshot snap = await SystemPressureProbe.sample(
    projectRootForDisk: projectRoot,
  );
  final bool minimizeRamNags = await UiNagPrefs.getMinimizeRamNags();
  if (!minimizeRamNags) {
    await MemorySafeModeController.instance.applyAutoFromRamProbe(
      snap,
      reason: 'pre_ios_pipeline',
    );
  }

  if (minimizeRamNags) {
    await SilentLog.info(
      'ios_build_memory_gate',
      'minimize_ram_nags proceed ${snap.oneLine()}',
    );
    return true;
  }

  final BuildPressureVerdict pressureVerdict =
      await BuildPressureGate.assess(projectRoot: projectRoot);

  if (!ctx.mounted) return true;

  Future<bool> tryAutoTerminalQueue(String reasonKo) async {
    final bool autoTerminal = await BuildRoutingPrefs.getAutoTerminalOnPressure();
    if (!autoTerminal && !batchDeployQueue) return false;
    if (bundleId == null || bundleId.isEmpty) return false;
    final String? devId =
        deviceId ?? DeviceConnectionMonitor.instance.deviceId;
    if (devId == null || devId.isEmpty || !ctx.mounted) return false;
    await SilentLog.info(
      'ios_build_memory_gate',
      'auto_terminal reason=$reasonKo ram=${snap.freeRamMb}',
    );
    final String? suffix =
        siblingBundleSuffix ?? await BuildRoutingPrefs.getSiblingBundleSuffix();
    final bool ok = await ExternalTerminalInstallQueue.enqueue(
      projectRoot: projectRoot,
      deviceId: devId,
      bundleId: bundleId,
      deviceNameHint: deviceNameHint,
      siblingBundleSuffix: suffix,
    );
    if (ctx.mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 8),
          content: Text(
            ok
                ? '▌ $reasonKo → Terminal **대기열** (작업 서랍 · 노란 ⏸).'
                : '▌ Terminal 대기열 등록 실패 — 작업 서랍 로그를 확인하세요.',
          ),
        ),
      );
    }
    return ok;
  }

  if (batchDeployQueue) {
    if (pressureVerdict.blocksProceed) {
      await SilentLog.info(
        'ios_build_memory_gate',
        'batch_abort_block ram=${snap.freeRamMb} swap=${snap.swapUsedMb}',
      );
      return false;
    }
    return true;
  }

  if (preferTerminalWhenWireless &&
      bundleId != null &&
      bundleId.isNotEmpty) {
    final bool autoTerminal =
        await BuildRoutingPrefs.getAutoTerminalOnPressure();
    final String? devId =
        deviceId ?? DeviceConnectionMonitor.instance.deviceId;
    final bool shakyWireless = (snap.freeRamMb ?? double.infinity) < 1200 ||
        snap.likelyToKillIosBuild ||
        snap.buildProcesses.length >= 4;
    if (autoTerminal && shakyWireless && devId != null && devId.isNotEmpty) {
      await SilentLog.info(
        'ios_build_memory_gate',
        'wireless_auto_terminal ram=${snap.freeRamMb}',
      );
      if (ctx.mounted) {
        final bool ok = await ExternalTerminalInstallQueue.enqueue(
          projectRoot: projectRoot,
          deviceId: devId,
          bundleId: bundleId,
          deviceNameHint: deviceNameHint,
          siblingBundleSuffix: siblingBundleSuffix,
        );
        if (ok) {
          ScaffoldMessenger.of(ctx).showSnackBar(
            const SnackBar(
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: 8),
              content: Text(
                '▌ 무선 배포 + RAM 부족 → Terminal 대기열 (작업 서랍 · 노란 ⏸).',
              ),
            ),
          );
          return false;
        }
      }
    }
  }

  final bool commaPath = IosProjectPathRisk.hasComma(projectRoot);
  // Swap-aware hard block: post-mortem attributes comma-path kills to
  // `comma_path_high_swap` when swap > 3500 MB, even with free RAM looking
  // healthy. Mirror rsync + xcodebuild on top of that pressure is what
  // pushes Delete Fix into jetsam. Match the post-mortem threshold here.
  final bool commaHighSwap =
      commaPath && ((snap.swapUsedMb ?? 0) > 3500);
  final bool generalPressureBlock =
      snap.likelyToKillIosBuild || (snap.buildProcesses.length >= 8);
  if (commaPath && (generalPressureBlock || commaHighSwap) ||
      generalPressureBlock) {
    await SilentLog.info(
      'ios_build_memory_gate',
      'hard_block ram=${snap.freeRamMb} swap=${snap.swapUsedMb} '
      'builds=${snap.buildProcesses.length} comma=$commaPath '
      'highSwap=$commaHighSwap',
    );

    final bool autoTerminal = await BuildRoutingPrefs.getAutoTerminalOnPressure();
    if (autoTerminal) {
      final bool ok = await tryAutoTerminalQueue(
        '메모리 압력 — Delete Fix 대신 Terminal',
      );
      if (ok) return false;
    }

    if (!ctx.mounted) return false;
    final String swapNote = commaHighSwap
        ? '\n\n▌ 지금 **스왑이 ${snap.swapUsedMb?.toStringAsFixed(0)} MB** '
            '쓰이고 있어요. 여유 RAM이 커 보여도 빌드 직후 Delete Fix가 강제 종료될 수 있어요.'
        : '';
    final String? devId =
        deviceId ?? DeviceConnectionMonitor.instance.deviceId;
    final bool canTerminal = !pressureVerdict.blocksProceed &&
        devId != null &&
        devId.isNotEmpty &&
        bundleId != null &&
        bundleId.isNotEmpty;

    if (await BuildRoutingPrefs.getAutoTerminalOnPressure() && canTerminal) {
      await tryAutoTerminalQueue('메모리 부족 — 자동 Terminal');
      return false;
    }

    if (!await BuildRoutingPrefs.getAutoTerminalOnPressure()) {
      await showDialog<void>(
        context: ctx,
        builder: (BuildContext dCtx) => AlertDialog(
          title: const Text('메모리 부족 — 지금은 시작할 수 없어요'),
          content: Text(
            '${snap.humanSummaryKo()}$swapNote\n\n'
            '▌ 더보기 → 빌드 라우팅에서 「RAM 낮을 때 자동 Terminal」을 켜면 '
            '이 확인 없이 Terminal로 넘깁니다.',
          ),
          actions: <Widget>[
            if (canTerminal)
              FilledButton(
                onPressed: () async {
                  Navigator.of(dCtx).pop();
                  await tryAutoTerminalQueue('수동 · Terminal에서 빌드');
                },
                child: const Text('Terminal에서 빌드'),
              ),
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(),
              child: const Text('취소'),
            ),
          ],
        ),
      );
    }
    return false;
  }

  if (!snap.shouldPromptUserBeforeHeavyIosBuild) {
    return true;
  }

  if (await BuildRoutingPrefs.getAutoTerminalOnPressure() &&
      bundleId != null &&
      bundleId.isNotEmpty) {
    final bool ok = await tryAutoTerminalQueue('RAM 주의 — 자동 Terminal');
    if (ok) return false;
  }

  await SilentLog.info(
    'ios_build_memory_gate',
    'dialog ram=${snap.freeRamMb} press=${snap.memPressureLevel?.label}',
  );

  if (!ctx.mounted) return true;

  final String? softDevId =
      deviceId ?? DeviceConnectionMonitor.instance.deviceId;
  final bool canOfferTerminal = !pressureVerdict.blocksProceed &&
      bundleId != null &&
      bundleId.isNotEmpty &&
      softDevId != null &&
      softDevId.isNotEmpty;

  if (await BuildRoutingPrefs.getAutoTerminalOnPressure() &&
      canOfferTerminal) {
    await tryAutoTerminalQueue('RAM 주의 — 자동 Terminal');
    return false;
  }

  final bool? go = await showDialog<bool>(
    context: ctx,
    barrierDismissible: false,
    builder: (BuildContext dCtx) {
      return AlertDialog(
        title: const Text('Mac 메모리가 빡빡해요'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text(
                '지금부터 Xcode·Flutter 가 RAM을 **한꺼번에** 씁니다.\n\n'
                '• 활동 모니터에 **여유가 많아 보여도**, 빌드 직후 순간적으로 '
                '남는 페이지가 거의 없어지면 맥이 Delete Fix를 **강제로 끌 수** '
                '있어요 (앱 버그가 아니라 메모리 회수입니다).\n'
                '• 아래 **여유 RAM** 은 vm_stat 기준 **순간 값**이라 전체 메모리 '
                '그래프와 숫자가 다르게 느껴질 수 있어요.\n'
                '• **스왑/압축** 칼럼이 크면(수 GB) 이미 메모리가 빡빡한 편입니다.\n\n'
                '▌ 조건에 맞으면 **메모리 절약 모드**는 이미 켜졌습니다(더보기 ⋮). '
                '가능하면 끄지 말고, 다른 무거운 앱을 닫은 뒤 '
                '「그래도 재설치」를 눌러 주세요.',
                style: TextStyle(height: 1.35),
              ),
              const SizedBox(height: 12),
              SelectableText(
                snap.humanSummaryKo(),
                style: const TextStyle(fontSize: 13, height: 1.35),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          if (canOfferTerminal)
            TextButton(
              onPressed: () async {
                Navigator.of(dCtx).pop(false);
                final String devId = softDevId;
                final String? suffix = siblingBundleSuffix ??
                    await BuildRoutingPrefs.getSiblingBundleSuffix();
                await ExternalTerminalInstallQueue.enqueue(
                  projectRoot: projectRoot,
                  deviceId: devId,
                  bundleId: bundleId!,
                  deviceNameHint: deviceNameHint,
                  siblingBundleSuffix: suffix,
                );
              },
              child: const Text('Terminal에서 빌드'),
            ),
          TextButton(
            onPressed: () async {
              await Process.run('open', const <String>['-a', 'Activity Monitor']);
            },
            child: const Text('활동 모니터'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dCtx).pop(true),
            child: const Text('그래도 재설치'),
          ),
        ],
      );
    },
  );
  return go == true;
}

Future<void> watchExternalTerminalJob(ExternalTerminalJob job) async {
  await for (final ExternalTerminalTick tick in job.watch()) {
    if (!tick.isDone) continue;
    final String msg = tick.succeeded
        ? '✓ Terminal 빌드·설치 완료!'
        : '✗ Terminal 빌드 실패. Terminal 창에서 오류를 확인하세요.';
    DeleteFixNavigator.messengerKey.currentState?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 10),
        content: Text(msg),
      ),
    );
    break;
  }
}
