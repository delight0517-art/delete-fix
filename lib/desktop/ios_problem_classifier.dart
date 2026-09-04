import 'ios_device_connectivity_probe.dart';

/// Coarse problem bins for **automatic routing** (install path, messaging).
/// Not medical-grade diagnosis — bounded heuristics only.
enum IosProblemKind {
  /// Both USB kernel hint + CoreDevice list look usable.
  healthyBothLayers,

  /// Finder/usb path may work but CoreDevice is flaky — prefer lockdownd tools.
  coreDeviceBrokenUsbHintOk,

  /// CoreDevice sees something but USB layer didn’t — often wireless / hub.
  coreDeviceOnlyWirelessLikely,

  /// Neither probe passed — cable, trust, power.
  noPhysicalPath,

  unknown,
}

class IosProblemClassifier {
  IosProblemClassifier._();

  static IosProblemKind fromConnectivity(IosDeviceConnectivityReport r) {
    switch (r.state) {
      case IosConnectivityState.bothLayersWork:
        return IosProblemKind.healthyBothLayers;
      case IosConnectivityState.usbmuxdOnlyCoreDeviceBroken:
        return IosProblemKind.coreDeviceBrokenUsbHintOk;
      case IosConnectivityState.coreDeviceOnly:
        return IosProblemKind.coreDeviceOnlyWirelessLikely;
      case IosConnectivityState.neitherLayerReachable:
        return IosProblemKind.noPhysicalPath;
    }
  }

  /// Short Korean label for job logs / transparency.
  static String labelKo(IosProblemKind k) => switch (k) {
        IosProblemKind.healthyBothLayers => '양호: USB·CoreDevice 모두 사용 가능한 상태로 보임',
        IosProblemKind.coreDeviceBrokenUsbHintOk =>
          'CoreDevice 불안 — USB(lockdownd) 쪽은 살아 있을 수 있음 → 우회 설치 우선',
        IosProblemKind.coreDeviceOnlyWirelessLikely =>
          '무선/네트워크 경로 중심 — USB 케이블과 다를 수 있음',
        IosProblemKind.noPhysicalPath =>
          '물리 경로 미확인 — 케이블·신뢰·전원·개발자 모드 확인',
        IosProblemKind.unknown => '분류 불명 — 아래 자동 시도 순서로 커버',
      };

  /// Explains built-in safety (no infinite hammering).
  static String immunityKo() =>
      '과도한 재시도 방지: 같은 흐름 안에서 웜업·우회는 **횟수·시간 제한**으로 '
      'Mac·iPhone을 보호합니다.';
}
