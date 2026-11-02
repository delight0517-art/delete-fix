import 'dart:async';

import 'core_device_uuid_resolver.dart';
import 'ios_simulator_mode_controller.dart';
import 'last_known_iphone_per_project.dart';
import 'silent_log.dart';

/// Resolves CoreDevice UUID for deploy / Terminal — **never** tied to the red
/// connection pill. Finder·USB·devicectl·직전 기억 중 하나만 있으면 진행.
class IosDeployDeviceResolver {
  IosDeployDeviceResolver._();

  /// live tab → currently connected USB/Wi-Fi device → saved fallback.
  static Future<IosDeployDevicePick?> resolve({
    String? liveDeviceId,
    String? liveDeviceName,
    String? projectRoot,
    bool persistListed = true,
  }) async {
    if (IosSimulatorModeController.instance.active) {
      final String? simId =
          IosSimulatorModeController.instance.selectedSimulatorId;
      if (simId != null && simId.trim().isNotEmpty) {
        return IosDeployDevicePick(
          deviceId: simId.trim(),
          deviceName: IosSimulatorModeController.instance.selectedSimulatorName,
          source: IosDeployDeviceSource.simulatorMode,
          tunnelConnected: true,
        );
      }
      return null;
    }

    final String? live = liveDeviceId?.trim();
    final String root = (projectRoot ?? '').trim();
    if (live != null && live.isNotEmpty) {
      return IosDeployDevicePick(
        deviceId: live,
        deviceName: liveDeviceName,
        source: IosDeployDeviceSource.liveTab,
      );
    }

    // Always refresh CoreDevice before trusting a saved UUID. Saved devices
    // may have moved from USB to Wi-Fi, or a different phone may now be live.
    final CoreDeviceUuidPick? listed = await CoreDeviceUuidResolver.pickBest();
    if (listed != null) {
      unawaited(
        LastKnownIphonePerProject.rememberGlobal(
          deviceId: listed.identifier,
          deviceName: listed.name,
        ),
      );
      if (persistListed && root.isNotEmpty) {
        unawaited(
          LastKnownIphonePerProject.remember(
            projectRoot: root,
            deviceId: listed.identifier,
            deviceName: listed.name,
          ),
        );
      }
      unawaited(
        SilentLog.info(
          'ios_deploy_device_resolver_listed',
          listed.logLineKo(),
        ),
      );
      return IosDeployDevicePick(
        deviceId: listed.identifier,
        deviceName: listed.name,
        source: IosDeployDeviceSource.devicectlListed,
        tunnelConnected: listed.tunnelConnected,
        rememberedSummaryKo: listed.logLineKo(),
      );
    }

    if (root.isNotEmpty) {
      final LastKnownIphoneRecord? perProject =
          await LastKnownIphonePerProject.get(root);
      if (perProject != null) {
        return IosDeployDevicePick(
          deviceId: perProject.deviceId,
          deviceName: perProject.deviceName,
          source: IosDeployDeviceSource.rememberedProject,
          rememberedSummaryKo: perProject.oneLineKo(),
        );
      }
    }

    final LastKnownIphoneRecord? global =
        await LastKnownIphonePerProject.globalMostRecent();
    if (global != null) {
      return IosDeployDevicePick(
        deviceId: global.deviceId,
        deviceName: global.deviceName,
        source: IosDeployDeviceSource.rememberedGlobal,
        rememberedSummaryKo: global.oneLineKo(),
      );
    }

    return null;
  }

  static Future<String> deviceIdOrEmpty({
    String? liveDeviceId,
    String? projectRoot,
  }) async {
    final IosDeployDevicePick? p = await resolve(
      liveDeviceId: liveDeviceId,
      projectRoot: projectRoot,
    );
    return p?.deviceId ?? '';
  }
}

enum IosDeployDeviceSource {
  liveTab,
  rememberedProject,
  rememberedGlobal,
  devicectlListed,
  simulatorMode,
}

class IosDeployDevicePick {
  const IosDeployDevicePick({
    required this.deviceId,
    this.deviceName,
    required this.source,
    this.rememberedSummaryKo,
    this.tunnelConnected = true,
  });

  final String deviceId;
  final String? deviceName;
  final IosDeployDeviceSource source;
  final String? rememberedSummaryKo;
  final bool tunnelConnected;

  bool get usingRemembered =>
      source == IosDeployDeviceSource.rememberedProject ||
      source == IosDeployDeviceSource.rememberedGlobal ||
      source == IosDeployDeviceSource.devicectlListed ||
      source == IosDeployDeviceSource.simulatorMode;

  String logLineKo() {
    switch (source) {
      case IosDeployDeviceSource.liveTab:
        return 'iPhone 탭 선택 · ${deviceName ?? deviceId}';
      case IosDeployDeviceSource.rememberedProject:
        return '직전 연결(이 프로젝트) · ${rememberedSummaryKo ?? deviceId}';
      case IosDeployDeviceSource.rememberedGlobal:
        return '직전 연결(전체) · ${rememberedSummaryKo ?? deviceId}';
      case IosDeployDeviceSource.devicectlListed:
        return 'devicectl 목록 · ${rememberedSummaryKo ?? deviceId}';
      case IosDeployDeviceSource.simulatorMode:
        return '시뮬 모드 · ${deviceName ?? deviceId}';
    }
  }
}
