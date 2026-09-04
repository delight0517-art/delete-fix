import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app_navigator.dart';
import 'crash_session_tracker.dart';
import 'failure_patterns.dart';
import 'job_log_persistence.dart';
import 'jobs.dart';
import 'mac_disk_space_recovery.dart';

/// Detects / recovers abrupt quit during iPhone reinstall (`ios_rebuild`).
class IosRebuildSurvival {
  IosRebuildSurvival._();

  /// Set on boot when we can resume the last interrupted reinstall.
  static IosRebuildResumeContext? pendingResume;

  /// macOS killed the process (jetsam / force quit) — no Dart stack in session.
  static bool looksLikeMacKilledDuringIosRebuild(Map<String, dynamic> crash) =>
      failureLogLooksLikeMacKilledDuringIosRebuildSession(crash);

  /// After crash detect: merge disk log into session, prep disk, store resume ctx.
  static Future<IosRebuildResumeContext?> applyBootRecovery(
    Map<String, dynamic> crash,
  ) async {
    final List<String> diskTail = await JobLogPersistence.readTail();
    if (diskTail.isNotEmpty) {
      crash['lastJobLogTail'] = diskTail;
      await CrashSessionTracker.instance.mergePendingJobLogTail(diskTail);
    }

    final Map<String, dynamic>? meta = await JobLogPersistence.readMeta();
    final String? projectPath =
        (meta?['projectPath'] as String?) ?? crash['activeProjectPath'] as String?;
    final String? deviceId = meta?['deviceId'] as String? ??
        crash['activeDeviceId'] as String?;
    final String? bundleId = meta?['bundleId'] as String? ??
        crash['activeBundleId'] as String?;

    if (projectPath != null && projectPath.isNotEmpty) {
      await MacDiskSpaceRecovery.ensureSpaceForIosBuild(
        log: (String line) {},
        projectBuildRoot: projectPath,
      );
    }

    if (deviceId != null &&
        bundleId != null &&
        projectPath != null &&
        projectPath.isNotEmpty) {
      final IosRebuildResumeContext ctx = IosRebuildResumeContext(
        deviceId: deviceId,
        projectRoot: projectPath,
        bundleId: bundleId,
        logTail: diskTail,
      );
      pendingResume = ctx;
      return ctx;
    }
    pendingResume = null;
    return null;
  }

  static void clearPendingResume() {
    pendingResume = null;
  }

  /// One-tap resume after user confirms in recovery sheet / snackbar action.
  static Future<void> resumeInterruptedReinstall(
    IosRebuildResumeContext ctx,
  ) async {
    if (!Platform.isMacOS) return;
    final InstallerPipeline pipe = InstallerPipeline(deviceId: ctx.deviceId);
    unawaited(
      pipe.rebuildAndInstall(
        projectRoot: ctx.projectRoot,
        bundleId: ctx.bundleId,
        launchAfter: true,
      ),
    );
    DeleteFixNavigator.messengerKey.currentState?.showSnackBar(
      const SnackBar(
        content: Text('▌ 중단됐던 iPhone 재설치를 다시 시작했어요.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

class IosRebuildResumeContext {
  const IosRebuildResumeContext({
    required this.deviceId,
    required this.projectRoot,
    required this.bundleId,
    this.logTail = const <String>[],
  });

  final String deviceId;
  final String projectRoot;
  final String bundleId;
  final List<String> logTail;
}
