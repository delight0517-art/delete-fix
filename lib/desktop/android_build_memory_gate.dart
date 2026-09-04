import 'package:flutter/material.dart';

import 'app_navigator.dart';
import 'build_routing_prefs.dart';
import 'memory_safe_mode.dart';
import 'silent_log.dart';
import 'system_pressure_probe.dart';

/// Whether APK build should run in-app or in Terminal (jetsam-safe).
enum AndroidApkBuildRoute { inApp, terminal }

/// Picks Terminal when RAM is tight — Gradle + Delete Fix GUI often gets SIGKILL.
Future<AndroidApkBuildRoute> resolveAndroidApkBuildRoute(
  String projectRoot,
) async {
  if (await BuildRoutingPrefs.getTerminalOnlyBuilds()) {
    return AndroidApkBuildRoute.terminal;
  }

  final SystemPressureSnapshot snap = await SystemPressureProbe.sample(
    projectRootForDisk: projectRoot,
  );
  await MemorySafeModeController.instance.applyAutoFromRamProbe(
    snap,
    reason: 'pre_android_apk',
  );

  final double? freeMb = snap.freeRamMb;
  final bool lowRam = freeMb != null && freeMb < 1800;
  final bool criticalRam = freeMb != null && freeMb < 900;
  final bool heavySwap = (snap.swapUsedMb ?? 0) > 3500;
  final bool manyBuilds = snap.buildProcesses.length >= 6;

  if (criticalRam ||
      lowRam ||
      heavySwap ||
      manyBuilds ||
      snap.likelyToKillIosBuild ||
      MemorySafeModeController.instance.active) {
    await SilentLog.info(
      'android_build_memory_gate',
      'route_terminal ram=$freeMb swap=${snap.swapUsedMb} '
      'builds=${snap.buildProcesses.length} memSafe=${MemorySafeModeController.instance.active}',
    );
    return AndroidApkBuildRoute.terminal;
  }

  final bool preferTerminal =
      await BuildRoutingPrefs.getAutoTerminalOnPressure();
  if (preferTerminal && freeMb != null && freeMb < 2500) {
    return AndroidApkBuildRoute.terminal;
  }

  return AndroidApkBuildRoute.inApp;
}

Future<void> showAndroidRoutedToTerminalSnack() async {
  final BuildContext? ctx = DeleteFixNavigator.rootKey.currentContext;
  if (ctx == null || !ctx.mounted) return;
  ScaffoldMessenger.of(ctx).showSnackBar(
    const SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: 10),
      content: Text(
        '▌ RAM이 낮아요 — Android APK는 **Terminal**에서 빌드합니다. '
        'Delete Fix가 꺼지지 않도록 앱 밖에서 Gradle을 돌려요.',
      ),
    ),
  );
}
