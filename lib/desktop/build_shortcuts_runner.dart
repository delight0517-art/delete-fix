import 'dart:io';

import 'package:flutter/material.dart';

import 'android_device_install.dart';
import 'android_device_probe.dart';
import 'build_shortcut.dart';
import 'build_shortcuts_discovery.dart';
import 'build_shortcuts_store.dart';
import 'deploy_tab_guard.dart';
import 'ios_build_route_coordinator.dart';
import 'ios_deploy_device_resolver.dart';
import 'ios_simulator_mode_controller.dart';
import 'jobs.dart';
import 'mac_build_terminal.dart';
import 'models.dart';
import 'native_apple_build.dart';
import 'project_display_name.dart';

class BuildShortcutRunResult {
  const BuildShortcutRunResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

/// One-tap **build + install** for a pinned shortcut (main window + IPC).
abstract final class BuildShortcutsRunner {
  BuildShortcutsRunner._();

  static Future<FlutterProject?> resolveProject(String projectRoot) async {
    return BuildShortcutsDiscovery.resolveProjectFromPath(projectRoot);
  }

  static bool isProjectBusy(String projectRoot) {
    final String norm = projectRoot.trim();
    for (final Job j in JobController.instance.jobs) {
      if (j.status != JobStatus.running) continue;
      final String? root = j.canonicalProjectRoot;
      if (root != null && root.trim() == norm) return true;
    }
    return false;
  }

  static Future<BuildShortcutRunResult> run(
    BuildShortcut shortcut, {
    String? liveIphoneDeviceId,
    String? liveIphoneDeviceName,
    BuildContext? snackContext,
  }) async {
    final FlutterProject? project = await resolveProject(shortcut.projectRoot);
    if (project == null) {
      return const BuildShortcutRunResult(
        ok: false,
        message: '프로젝트 폴더를 찾지 못했어요 — 바로가기를 삭제하고 다시 등록하세요.',
      );
    }

    final DeployTabGuardVerdict guard = await DeployTabGuard.evaluate(
      tab: switch (shortcut.platform) {
        BuildShortcutPlatform.iphone => DeployActiveTab.iphone,
        BuildShortcutPlatform.android => DeployActiveTab.android,
        BuildShortcutPlatform.mac => DeployActiveTab.mac,
      },
      project: project,
    );
    if (!guard.mayProceed) {
      return BuildShortcutRunResult(
        ok: false,
        message: guard.bodyKo ?? '이 프로젝트는 지금 빌드할 수 없어요.',
      );
    }

    switch (shortcut.platform) {
      case BuildShortcutPlatform.iphone:
        return _runIphone(
          project,
          liveDeviceId: liveIphoneDeviceId,
          liveDeviceName: liveIphoneDeviceName,
        );
      case BuildShortcutPlatform.android:
        return _runAndroid(project);
      case BuildShortcutPlatform.mac:
        return _runMac(project, snackContext);
    }
  }

  static Future<BuildShortcutRunResult> _runIphone(
    FlutterProject project, {
    String? liveDeviceId,
    String? liveDeviceName,
  }) async {
    final IosDeployDevicePick? pick = await IosDeployDeviceResolver.resolve(
      liveDeviceId: liveDeviceId,
      liveDeviceName: liveDeviceName,
      projectRoot: project.rootPath,
    );
    final String? deviceId = pick?.deviceId;
    if (deviceId == null || deviceId.isEmpty) {
      return BuildShortcutRunResult(
        ok: false,
        message: IosSimulatorModeController.instance.active
            ? '시뮬 모드를 켜거나 폰을 USB로 연결하세요.'
            : 'iPhone을 선택하거나 USB로 연결하세요.',
      );
    }

    final bool flutter = await isFlutterProjectFolder(project.rootPath);
    final bool native =
        !flutter &&
        isNativeAppleBuildableKind(project.kind) &&
        discoverNativeXcodeLayout(project.rootPath) != null;
    if (!flutter && !native) {
      return const BuildShortcutRunResult(
        ok: false,
        message: 'Flutter 또는 Xcode 프로젝트만 iPhone 바로가기 빌드가 가능해요.',
      );
    }

    String? bundle;
    if (flutter) {
      bundle = await readIosBundleIdFromFlutterProject(project.rootPath);
    } else {
      bundle = project.iosBundleIds.isNotEmpty
          ? project.iosBundleIds.first
          : null;
    }
    if (bundle == null || bundle.isEmpty) {
      return const BuildShortcutRunResult(
        ok: false,
        message: '번들 ID를 읽지 못했어요.',
      );
    }

    final bool ok = await IosBuildRouteCoordinator.launchTerminalOnly(
      projectRoot: project.rootPath,
      bundleId: bundle,
      deviceId: deviceId,
      deviceNameHint: pick?.deviceName ?? liveDeviceName,
      productNameHint: project.productName,
    );
    return BuildShortcutRunResult(
      ok: ok,
      message: ok
          ? '▌ Terminal에서 ${project.productName} 빌드·설치를 시작했어요.'
          : 'Terminal 빌드를 시작하지 못했어요 (RAM 부족 또는 대기열 거부).',
    );
  }

  static Future<BuildShortcutRunResult> _runAndroid(
    FlutterProject project,
  ) async {
    final ConnectedAndroidDevice? live =
        await AndroidDeviceProbe.pickDefaultReadyDevice();
    final AndroidDeviceTarget? target =
        await AndroidDeviceInstall.resolveTarget(
          projectRoot: project.rootPath,
          liveDevice: live,
        );
    if (target == null) {
      return const BuildShortcutRunResult(
        ok: false,
        message: 'Android 기기를 찾지 못했어요 — USB 디버깅을 확인하세요.',
      );
    }

    final String appTitle = await ProjectDisplayName.resolveForAndroid(
      project.rootPath,
    );
    final Job job = JobController.instance.add(
      title: '$appTitle · Android 바로가기 설치',
      subtitle: 'USB · adb',
    );
    job.bindProjectRoot(project.rootPath);

    final AndroidDeviceInstallResult result =
        await AndroidDeviceInstall.buildAndInstallViaTerminal(
          projectRoot: project.rootPath,
          attachJob: job,
          liveDevice: live,
          alsoExportKakao: true,
        );

    return BuildShortcutRunResult(ok: result.success, message: result.message);
  }

  static Future<BuildShortcutRunResult> _runMac(
    FlutterProject project,
    BuildContext? snackContext,
  ) async {
    if (snackContext != null) {
      await MacBuildTerminal.launchWithSnack(
        context: snackContext,
        project: project,
      );
      return BuildShortcutRunResult(
        ok: true,
        message: '▌ Terminal에서 ${project.productName} Mac 빌드를 시작했어요.',
      );
    }
    final bool ok = await MacBuildTerminal.launch(project: project);
    return BuildShortcutRunResult(
      ok: ok,
      message: ok
          ? '▌ Terminal에서 ${project.productName} Mac 빌드를 시작했어요.'
          : 'Mac Terminal 빌드를 시작하지 못했어요.',
    );
  }

  static Future<BuildShortcut?> addFromProject(
    FlutterProject project,
    BuildShortcutPlatform platform,
  ) {
    return BuildShortcutsStore.instance.addProject(
      project: project,
      platform: platform,
    );
  }
}

Future<String?> readIosBundleIdFromFlutterProject(String projectRoot) async {
  try {
    final File pbx = File('$projectRoot/ios/Runner.xcodeproj/project.pbxproj');
    if (!await pbx.exists()) return null;
    final String text = await pbx.readAsString();
    final RegExp rx = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;\s]+)');
    final Iterable<RegExpMatch> matches = rx.allMatches(text);
    for (final RegExpMatch m in matches) {
      final String id = m.group(1) ?? '';
      if (id.isEmpty || id.contains(r'$(inherited)')) continue;
      if (id.startsWith(r'com.example')) continue;
      return id.replaceAll('"', '');
    }
  } catch (_) {}
  return null;
}
