import 'dart:async';

import 'android_apk_export.dart';
import 'build_pressure_gate.dart';
import 'deploy_track_store.dart';
import 'android_device_install.dart';
import 'android_device_probe.dart';
import 'deploy_backlog_iphone_actions.dart';
import 'ios_deploy_device_resolver.dart';
import 'terminal_ram_gate.dart';
import 'ios_runner_bundle_patch.dart';
import 'jobs.dart';
import 'project_display_name.dart';
import 'project_todo_failure_writer.dart';
import 'terminal_only_build_policy.dart';
import 'website_deploy_prefs.dart';
import 'website_deploy_runner.dart';
import 'website_project.dart';

/// Runs checked backlog rows **one at a time** via the same job drawer queue
/// as manual 「재설치」 / Mac rebuild / Android APK.
class DeployQueueRunner {
  DeployQueueRunner._();

  static bool _running = false;
  static bool get isRunning => _running;

  static Future<DeployQueueRunReport> runSelected({
    required List<DeployBacklogEntry> entries,
    required String? iphoneDeviceId,
    String? iphoneDeviceName,
    bool launchIphoneAfter = true,
    void Function(String line)? log,
  }) async {
    if (_running) {
      return const DeployQueueRunReport(
        attempted: 0,
        succeeded: 0,
        failed: 0,
        skipped: 0,
        message: '이미 배포 대기열이 실행 중입니다.',
      );
    }

    final List<DeployBacklogEntry> work = entries
        .where((DeployBacklogEntry e) => e.canQueue)
        .toList();
    if (work.isEmpty) {
      return const DeployQueueRunReport(
        attempted: 0,
        succeeded: 0,
        failed: 0,
        skipped: 0,
        message: '선택된 항목이 없습니다.',
      );
    }

    _running = true;
    var succeeded = 0;
    var failed = 0;
    var skipped = 0;
    final int total = work.length;

    final Job coordinator = JobController.instance.add(
      title: '배포 대기열',
      subtitle: '$total개',
    );
    coordinator.appendLine(
      '▌ 선택한 항목을 **작업 서랍**에 하나씩 넣어 실행합니다 '
      '(수동 「재설치」와 같은 방식).',
    );
    coordinator.appendLine('▌ iPhone 항목: USB 기기 선택 · 잠금 해제 · 개발자 모드가 필요해요.');
    coordinator.appendLine(
      '▌ RAM이 낮아도 **Terminal은 즉시** 엽니다 (빌드는 Terminal에서 · Delete Fix는 대기하지 않음).',
    );

    void append(String line) {
      coordinator.appendLine(line);
      log?.call(line);
    }

    try {
      String? batchIphoneId = iphoneDeviceId?.trim();
      String? batchIphoneName = iphoneDeviceName?.trim();
      if (batchIphoneId == null || batchIphoneId.isEmpty) {
        final IosDeployDevicePick? auto = await IosDeployDeviceResolver.resolve(
          liveDeviceId: batchIphoneId,
          liveDeviceName: batchIphoneName,
        );
        if (auto != null) {
          batchIphoneId = auto.deviceId;
          batchIphoneName = auto.deviceName;
          append(
            '▌ iPhone 탭 미선택/연결끊김 표시 — **${auto.logLineKo()}** '
            '로 배포 대기열(Terminal)을 진행합니다.',
          );
          if (!auto.tunnelConnected) {
            append(
              '▌ CoreDevice 터널이 `connected` 가 아니어도 Terminal 빌드는 '
              '시도합니다 (lockdownd·직전 UUID).',
            );
          }
        }
      }

      await TerminalRamGate.ensureSafeToLaunchTerminal(
        coordinator,
        deployBatchQueue: true,
      );

      for (var i = 0; i < work.length; i++) {
        final BuildPressureVerdict ramGate = await BuildPressureGate.assess(
          projectRoot: work[i].projectRoot,
        );
        if (ramGate.blocksProceed) {
          final int remaining = work.length - i;
          skipped += remaining;
          append(
            '⊘ RAM 부족 — 남은 $remaining개 **중단** '
            '(여유 ${ramGate.snap.freeRamMb?.toStringAsFixed(0) ?? "?"} MB · 실패 아님).',
          );
          append('▌ 다른 앱을 닫고 RAM이 회복된 뒤 남은 항목만 다시 선택해 실행하세요.');
          break;
        }

        final DeployBacklogEntry e = work[i];
        append(
          '▌ ── ${i + 1}/$total · ${e.displayTitle} (${e.platform.labelKo}) ──',
        );

        final _DeployOneOutcome outcome = await _dispatchOne(
          e,
          iphoneDeviceId: batchIphoneId,
          iphoneDeviceName: batchIphoneName,
          launchIphoneAfter: launchIphoneAfter,
        );

        switch (outcome.kind) {
          case _DeployOneOutcomeKind.success:
            succeeded++;
            append('▌ ✓ ${outcome.summary}');
          case _DeployOneOutcomeKind.skipped:
            skipped++;
            append('▌ ⊘ 건너뜀 — ${outcome.summary}');
          case _DeployOneOutcomeKind.failed:
            failed++;
            append('▌ ✗ ${outcome.summary}');
            // 실패 → 대상 프로젝트 자신의 TODO.md에 자동 기록 (2026-08-13,
            // 사용자 요청) — 다음 "앱들 todo 진행해줘"에서 박새로이가 픽업.
            unawaited(
              ProjectTodoFailureWriter.record(
                projectRoot: e.projectRoot,
                stepKo: 'Delete Fix ${e.platform.labelKo} 배포',
                logTail: outcome.summary,
              ),
            );
        }

        if (i < work.length - 1) {
          await Future<void>.delayed(const Duration(milliseconds: 600));
        }
      }

      final String summary = '완료: 성공 $succeeded · 실패 $failed · 건너뜀 $skipped';
      append('▌ $summary');
      if (failed == 0) {
        coordinator.finishSuccess();
      } else {
        coordinator.finishFailed();
      }
      if (skipped > 0 && failed == 0 && succeeded == 0) {
        coordinator.appendLine(
          '▌ RAM·설정 때문에 빌드를 시작하지 않았을 수 있어요 — '
          '위 숫자는 **실패 0**이면 앱이 크래시 난 것이 아닙니다.',
        );
      }

      return DeployQueueRunReport(
        attempted: total,
        succeeded: succeeded,
        failed: failed,
        skipped: skipped,
        message: summary,
      );
    } finally {
      _running = false;
    }
  }

  static Future<_DeployOneOutcome> _dispatchOne(
    DeployBacklogEntry e, {
    required String? iphoneDeviceId,
    String? iphoneDeviceName,
    required bool launchIphoneAfter,
  }) async {
    final String local = e.localVersion;
    try {
      switch (e.platform) {
        case DeployPlatform.iphone:
          final DeployBacklogIphoneTarget? iphoneTarget =
              await DeployBacklogIphoneActions.resolve(
                projectRoot: e.projectRoot,
                liveDeviceId: iphoneDeviceId,
                liveDeviceName: iphoneDeviceName,
              );
          if (iphoneTarget == null || !iphoneTarget.hasDevice) {
            return const _DeployOneOutcome(
              kind: _DeployOneOutcomeKind.skipped,
              summary: 'iPhone UUID 없음 — USB·devicectl·직전 기억 모두 없음',
            );
          }

          final Job job = JobController.instance.add(
            title: '재설치',
            subtitle: e.folderName,
          );
          job.bindProjectRoot(e.projectRoot);
          if (iphoneTarget.usingRemembered) {
            job.appendLine(
              '▌ **${iphoneTarget.rememberedSummaryKo ?? iphoneTarget.deviceId}** '
              '(상단 연결 표시와 무관하게 Terminal 실행)',
            );
          }

          final String? bundle =
              e.bundleId ?? (await readFlutterIosRunnerBundleId(e.projectRoot));
          if (bundle == null || bundle.isEmpty) {
            return const _DeployOneOutcome(
              kind: _DeployOneOutcomeKind.skipped,
              summary: 'ios/Runner 번들 ID를 읽지 못함',
            );
          }

          final bool flutter = await isFlutterProjectFolder(e.projectRoot);
          if (flutter) {
            final bool terminalQueued =
                await DeployBacklogIphoneActions.launchTerminalReinstall(
                  entry: e,
                  target: iphoneTarget,
                  deployBatchQueue: true,
                );
            if (terminalQueued) {
              await DeployTrackStore.instance.recordDeploy(
                projectRoot: e.projectRoot,
                platform: DeployPlatform.iphone,
                localVersionLabel: local,
                bundleId: bundle,
                success: true,
                routeLabel: 'terminal',
              );
              job.appendLine('▌ Terminal 대기열 등록 완료 — 작업 서랍에서 순서 확인');
              job.finishSuccess();
              return _DeployOneOutcome(
                kind: _DeployOneOutcomeKind.success,
                summary: '${e.folderName} · Terminal 대기열',
              );
            }
          } else {
            final InstallerPipeline pipe = InstallerPipeline(
              deviceId: iphoneTarget.deviceId,
              deviceDisplayName: iphoneTarget.deviceName ?? iphoneDeviceName,
            );
            final bool ok = await _runNativeIos(
              job,
              pipe,
              e,
              bundle,
              launchIphoneAfter,
            );
            if (ok) {
              await DeployTrackStore.instance.recordDeploy(
                projectRoot: e.projectRoot,
                platform: DeployPlatform.iphone,
                localVersionLabel: local,
                bundleId: bundle,
                success: true,
                routeLabel: 'in_app',
              );
              return _DeployOneOutcome(
                kind: _DeployOneOutcomeKind.success,
                summary: '${e.folderName} · iPhone (native)',
              );
            }
          }

          final String tail = _jobLogTail(job, maxLines: 4);
          job.finishFailed();
          return _DeployOneOutcome(
            kind: _DeployOneOutcomeKind.failed,
            summary: tail.isEmpty
                ? '${e.folderName} · Terminal 시작 실패'
                : '${e.folderName} · $tail',
          );

        case DeployPlatform.mac:
          final Job job = JobController.instance.add(
            title: 'Mac 재빌드 + 실행',
            subtitle: e.folderName,
          );
          job.bindProjectRoot(e.projectRoot);
          final String? path = await rebuildMacAndLaunch(
            projectRoot: e.projectRoot,
            expectedBundlePath:
                '${e.projectRoot}/build/macos/Build/Products/Release',
            attachJob: job,
          );
          if (TerminalOnlyBuildPolicy.macRebuildSucceeded(path)) {
            await DeployTrackStore.instance.recordDeploy(
              projectRoot: e.projectRoot,
              platform: DeployPlatform.mac,
              localVersionLabel: local,
              success: true,
              routeLabel: TerminalOnlyBuildPolicy.isTerminalLaunchSentinel(path)
                  ? 'terminal'
                  : 'in_app',
            );
            return _DeployOneOutcome(
              kind: _DeployOneOutcomeKind.success,
              summary: TerminalOnlyBuildPolicy.isTerminalLaunchSentinel(path)
                  ? '${e.folderName} · Mac · Terminal'
                  : '${e.folderName} · Mac',
            );
          }
          return _DeployOneOutcome(
            kind: _DeployOneOutcomeKind.failed,
            summary: '${e.folderName} · Mac (${job.status.name})',
          );

        case DeployPlatform.android:
          final String appTitle = await ProjectDisplayName.resolveForAndroid(
            e.projectRoot,
          );
          final Job job = JobController.instance.add(
            title: '$appTitle · Android 폰 설치',
            subtitle: '배포 대기열',
          );
          job.bindProjectRoot(e.projectRoot);
          final ConnectedAndroidDevice? live =
              await AndroidDeviceProbe.pickDefaultReadyDevice();
          AndroidApkExportResult r;
          if (live != null) {
            job.appendLine(
              '▌ 연결된 Android: ${live.displayLabel} — Terminal 빌드·설치',
            );
            await AndroidDeviceInstall.buildAndInstallViaTerminal(
              projectRoot: e.projectRoot,
              attachJob: job,
              liveDevice: live,
              alsoExportKakao: true,
              batchDeployQueue: true,
            );
            await waitForJobFinished(job);
            r = AndroidApkExportResult(
              success: job.status == JobStatus.success,
              message: job.status == JobStatus.success
                  ? 'Android 폰 설치 완료'
                  : 'Android Terminal 실패',
              usedTerminal: true,
            );
          } else {
            job.appendLine('▌ Android 폰 미연결 — **카톡용 APK**만 Terminal/앱에서 만듭니다.');
            r = await buildAndExportAndroidApkForKakao(
              projectRoot: e.projectRoot,
              attachJob: job,
            );
          }
          if (r.success) {
            await DeployTrackStore.instance.recordDeploy(
              projectRoot: e.projectRoot,
              platform: DeployPlatform.android,
              localVersionLabel: local,
              success: true,
              routeLabel: r.usedTerminal ? 'terminal' : 'in_app',
            );
            return _DeployOneOutcome(
              kind: _DeployOneOutcomeKind.success,
              summary: '${e.folderName} · Android',
            );
          }
          return _DeployOneOutcome(
            kind: _DeployOneOutcomeKind.failed,
            summary: '${e.folderName} · Android',
          );

        case DeployPlatform.website:
          if (!await WebsiteDeployPrefs.getFeatureEnabled()) {
            return const _DeployOneOutcome(
              kind: _DeployOneOutcomeKind.skipped,
              summary: 'Website 배포가 설정에서 꺼져 있음',
            );
          }
          final WebsiteProject? web = await websiteProjectFromRoot(
            e.projectRoot,
          );
          if (web == null) {
            return const _DeployOneOutcome(
              kind: _DeployOneOutcomeKind.skipped,
              summary: 'package.json dev/start 스크립트 없음',
            );
          }
          final Job job = JobController.instance.add(
            title: 'Website dev',
            subtitle: e.folderName,
          );
          job.bindProjectRoot(e.projectRoot);
          final String cmd = await WebsiteDeployPrefs.devCommandFor(
            e.projectRoot,
          );
          final bool ok = await WebsiteDeployRunner.runDevInTerminal(
            projectRoot: e.projectRoot,
            devCommand: cmd,
            attachJob: job,
            deployBatchQueue: true,
          );
          if (ok) {
            return _DeployOneOutcome(
              kind: _DeployOneOutcomeKind.success,
              summary: '${e.folderName} · Website · $cmd',
            );
          }
          return _DeployOneOutcome(
            kind: job.status == JobStatus.cancelled
                ? _DeployOneOutcomeKind.skipped
                : _DeployOneOutcomeKind.failed,
            summary: '${e.folderName} · Website (${job.status.name})',
          );
      }
    } catch (err) {
      return _DeployOneOutcome(
        kind: _DeployOneOutcomeKind.failed,
        summary: '${e.folderName}: $err',
      );
    }
  }

  static Future<bool> _runNativeIos(
    Job job,
    InstallerPipeline pipe,
    DeployBacklogEntry e,
    String bundle,
    bool launchAfter,
  ) async {
    final bool started = await pipe.rebuildNativeIosAndInstall(
      projectRoot: e.projectRoot,
      productNameGuess: e.productName,
      bundleIdGuess: bundle,
      launchAfter: launchAfter,
      attachJob: job,
    );
    if (job.isRunning) {
      return waitForJobFinished(job);
    }
    return started;
  }
}

enum _DeployOneOutcomeKind { success, failed, skipped }

class _DeployOneOutcome {
  const _DeployOneOutcome({required this.kind, required this.summary});

  final _DeployOneOutcomeKind kind;
  final String summary;
}

String _jobLogTail(Job job, {int maxLines = 3}) {
  final List<String> lines = job.log
      .where((String l) => l.trim().isNotEmpty)
      .toList();
  if (lines.isEmpty) return '';
  final Iterable<String> tail = lines.length <= maxLines
      ? lines
      : lines.sublist(lines.length - maxLines);
  return tail
      .map((String l) => l.replaceFirst(RegExp(r'^▌\s*'), '').trim())
      .where((String l) => l.isNotEmpty)
      .join(' · ');
}

class DeployQueueRunReport {
  const DeployQueueRunReport({
    required this.attempted,
    required this.succeeded,
    required this.failed,
    required this.skipped,
    required this.message,
  });

  final int attempted;
  final int succeeded;
  final int failed;
  final int skipped;
  final String message;
}
