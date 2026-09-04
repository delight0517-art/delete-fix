import 'dart:async';

import 'package:flutter/material.dart';

import 'app_navigator.dart';
import 'build_artifact_paths.dart';
import 'build_pressure_gate.dart';
import 'crash_session_tracker.dart';
import 'external_terminal_android_queue.dart';
import 'job_log_persistence.dart';
import 'jobs.dart';
import 'project_display_name.dart';
import 'silent_log.dart';

/// Android APK: **Terminal-first** (mirror iPhone) — no heavy Gradle in Delete Fix.
abstract final class AndroidBuildRouteCoordinator {
  AndroidBuildRouteCoordinator._();

  /// Opens Terminal to `flutter build apk` + `adb install` on [adbSerial].
  static Future<bool> launchTerminalDeviceInstall({
    required String projectRoot,
    required String adbSerial,
    String? deviceNameHint,
    String? applicationId,
    String? exportApkPath,
    Job? attachJob,
    bool alsoExportKakao = true,
    bool batchDeployQueue = false,
  }) async {
    if (!await BuildPressureGate.ensureCanProceed(
      kind: BuildPressureWorkKind.androidTerminalHosted,
      projectRoot: projectRoot,
      batchDeployQueue: batchDeployQueue,
    )) {
      attachJob?.appendLine('✗ RAM이 너무 낮아 Android Terminal 대기열에 넣지 않았어요.');
      return false;
    }

    if (attachJob != null) {
      try {
        await JobLogPersistence.beginJob(
          jobId: attachJob.id,
          title: attachJob.title,
          subtitle: attachJob.subtitle,
          phase: 'android_terminal',
          projectPath: projectRoot,
        );
        if (attachJob.log.isNotEmpty) {
          await JobLogPersistence.flushNow(List<String>.from(attachJob.log));
        }
      } catch (_) {}
      unawaited(
        CrashSessionTracker.instance.heartbeat(
          phase: 'android_terminal',
          jobTitle: attachJob.title,
          jobSubtitle: attachJob.subtitle,
          projectPath: projectRoot,
        ),
      );
    }

    await SilentLog.info(
      'android_build_route',
      'terminal_device_install project=${projectRoot.split('/').last} '
          'serial=$adbSerial',
    );

    final String appTitle = await ProjectDisplayName.resolveForAndroid(
      projectRoot,
    );
    final Job job =
        attachJob ??
        JobController.instance.add(
          title: '$appTitle · Android Terminal 설치',
          subtitle: 'USB · adb',
        );
    job.bindProjectRoot(projectRoot);

    final String exportPath =
        exportApkPath ??
        await BuildArtifactPaths.androidKakaoExportApkPath(projectRoot);

    final bool ok = await ExternalTerminalAndroidApkQueue.enqueueDeviceInstall(
      job: job,
      projectRoot: projectRoot,
      adbSerial: adbSerial,
      exportApkPath: exportPath,
      applicationId: applicationId,
      deviceNameHint: deviceNameHint,
      alsoExportKakao: alsoExportKakao,
      deployBatchQueue: batchDeployQueue,
    );

    final BuildContext? ctx = DeleteFixNavigator.rootKey.currentContext;
    if (ctx != null && ctx.mounted) {
      final int q = ExternalTerminalAndroidApkQueue.instance.pendingCount;
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 8),
          content: Text(
            ok
                ? (batchDeployQueue && q > 0
                      ? '▌ Android Terminal 대기열 ($q개 대기) — 작업 서랍 확인'
                      : '▌ Android Terminal 빌드·폰 설치 시작')
                : '▌ Terminal을 열지 못했어요 — 「터미널 명령 복사」를 쓰세요.',
          ),
        ),
      );
    }
    return ok;
  }
}
