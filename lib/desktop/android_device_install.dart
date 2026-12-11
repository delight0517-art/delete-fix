import 'dart:async';

import 'android_build_route_coordinator.dart';
import 'android_device_probe.dart';
import 'android_project.dart';
import 'build_artifact_paths.dart';
import 'jobs.dart';
import 'last_known_android_per_project.dart';
import 'project_display_name.dart';
import 'terminal_job_commands.dart';

class AndroidDeviceInstallResult {
  const AndroidDeviceInstallResult({
    required this.success,
    required this.message,
    this.usedTerminal = false,
    this.adbSerial,
  });

  final bool success;
  final String message;
  final bool usedTerminal;
  final String? adbSerial;
}

/// Resolves USB/emulator target: live adb list → last-known per project.
class AndroidDeviceTarget {
  const AndroidDeviceTarget({
    required this.adbSerial,
    this.deviceLabel,
    this.usingRemembered = false,
  });

  final String adbSerial;
  final String? deviceLabel;
  final bool usingRemembered;
}

abstract final class AndroidDeviceInstall {
  AndroidDeviceInstall._();

  static Future<AndroidDeviceTarget?> resolveTarget({
    required String projectRoot,
    ConnectedAndroidDevice? liveDevice,
  }) async {
    if (liveDevice != null && liveDevice.isReady) {
      return AndroidDeviceTarget(
        adbSerial: liveDevice.serial,
        deviceLabel: liveDevice.displayLabel,
      );
    }
    final LastKnownAndroidRecord? lk =
        await LastKnownAndroidPerProject.get(projectRoot) ??
        await LastKnownAndroidPerProject.globalMostRecent();
    if (lk == null) return null;
    return AndroidDeviceTarget(
      adbSerial: lk.adbSerial,
      deviceLabel: lk.deviceLabel,
      usingRemembered: true,
    );
  }

  /// **Terminal-only** build + `adb install` (iPhone Terminal 패턴과 동일).
  static Future<AndroidDeviceInstallResult> buildAndInstallViaTerminal({
    required String projectRoot,
    Job? attachJob,
    ConnectedAndroidDevice? liveDevice,
    bool alsoExportKakao = true,
    bool batchDeployQueue = false,
  }) async {
    final AndroidProjectCheck check = await inspectAndroidProject(projectRoot);
    if (!check.canBuildApk) {
      return AndroidDeviceInstallResult(
        success: false,
        message: '${check.headlineKo}\n${check.detailKo}',
      );
    }

    final AndroidDeviceTarget? target = await resolveTarget(
      projectRoot: projectRoot,
      liveDevice: liveDevice,
    );
    if (target == null) {
      return const AndroidDeviceInstallResult(
        success: false,
        message:
            '연결된 Android 폰이 없어요.\n'
            'USB 디버깅 · 개발자 옵션을 켠 뒤 `adb devices`에 **device**로 보이게 하세요.',
      );
    }

    final String appTitle = await ProjectDisplayName.resolveForAndroid(
      projectRoot,
    );
    final Job job =
        attachJob ??
        JobController.instance.add(
          title: '$appTitle · Android 폰 설치',
          subtitle: 'USB · adb',
        );
    job.bindProjectRoot(projectRoot);
    TerminalJobCommands.ensureCopyTerminalAction(job);

    if (target.usingRemembered) {
      job.appendLine(
        '▌ 폰 목록에 없어도 **직전 adb 기기**로 Terminal 설치: '
        '${target.deviceLabel ?? target.adbSerial}',
      );
    } else {
      job.appendLine(
        '▌ 연결된 Android: ${target.deviceLabel ?? target.adbSerial}',
      );
    }
    job.appendLine(
      '▌ **Terminal SOP**: devices → idle(90s cap) → build → **adb guaranteed install**.',
    );

    final String? appId = await readAndroidApplicationId(projectRoot);
    final String exportPath = await _plannedKakaoPath(projectRoot);

    final bool ok =
        await AndroidBuildRouteCoordinator.launchTerminalDeviceInstall(
          projectRoot: projectRoot,
          adbSerial: target.adbSerial,
          deviceNameHint: target.deviceLabel,
          applicationId: appId,
          exportApkPath: exportPath,
          attachJob: job,
          alsoExportKakao: alsoExportKakao,
          batchDeployQueue: batchDeployQueue,
        );

    if (ok) {
      unawaited(
        LastKnownAndroidPerProject.remember(
          projectRoot: projectRoot,
          adbSerial: target.adbSerial,
          deviceLabel: target.deviceLabel,
          applicationId: appId,
        ),
      );
      if (attachJob == null) {
        return AndroidDeviceInstallResult(
          success: true,
          message: 'Terminal 대기열에 넣었어요 — 작업 서랍에서 진행을 확인하세요.',
          usedTerminal: true,
          adbSerial: target.adbSerial,
        );
      }
    }

    return AndroidDeviceInstallResult(
      success: ok,
      message: ok ? 'Terminal 시작' : 'Terminal을 시작하지 못했어요.',
      usedTerminal: true,
      adbSerial: target.adbSerial,
    );
  }

  static Future<String> _plannedKakaoPath(String projectRoot) async {
    return BuildArtifactPaths.androidKakaoExportApkPath(projectRoot);
  }
}
