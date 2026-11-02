import 'dart:async';
import 'dart:io';

import 'device_tunnel_json.dart';

/// Two-layer connectivity probe for a paired iPhone.
///
/// macOS has **two parallel stacks** for reaching a connected iPhone:
///
/// 1. **lockdownd / usbmuxd** — the original (iTunes-era) stack. This is what
///    **Finder** uses to show the iPhone in its sidebar, what `ios-deploy`
///    talks to, and what `ideviceinstaller` talks to. Lives at the kernel
///    USB layer, so if the device shows up in `ioreg` it's plugged in.
///
/// 2. **CoreDevice** — the newer (Xcode 15+) XPC-based stack required for
///    iOS 17+ debugging. `xcrun devicectl`, `flutter install` (for iOS 17+),
///    Xcode 16's `Devices and Simulators`, and the Flutter device picker all
///    use this. Can be broken even when (1) is healthy, especially after
///    macOS sleep, USB bus reset, or a previous interrupted build.
///
/// When (1) works but (2) is broken (the most common Delete Fix failure
/// case), `devicectl` will sit there spinning until our SIGTERM kills it.
/// We should **skip devicectl strategies entirely** and use `ios-deploy` —
/// which talks the lockdownd path the user can already see working in
/// Finder.
class IosDeviceConnectivityProbe {
  IosDeviceConnectivityProbe._();

  static String _cap(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max)}…';

  /// Run both layer checks in parallel. Bounded by [overallTimeout] —
  /// caller should call this *before* picking install strategies, so it
  /// must be fast.
  static Future<IosDeviceConnectivityReport> probe({
    String? expectedUdid,
    Duration overallTimeout = const Duration(seconds: 7),
  }) async {
    final DateTime t0 = DateTime.now();
    final Future<_LayerProbeResult> usbmuxdFut =
        _probeUsbmuxdDetailed(expectedUdid: expectedUdid).timeout(
          const Duration(seconds: 5),
          onTimeout: () => const _LayerProbeResult(
            ok: false,
            detail: 'USB(ioreg) 프로브 시간 초과(5s)',
          ),
        );
    final Future<_LayerProbeResult> coreFut =
        _probeCoreDeviceDetailed(expectedUdid: expectedUdid).timeout(
          const Duration(seconds: 6),
          onTimeout: () => const _LayerProbeResult(
            ok: false,
            detail: 'CoreDevice(devicectl list) 프로브 시간 초과(6s)',
          ),
        );

    final List<_LayerProbeResult> results =
        await Future.wait<_LayerProbeResult>(<Future<_LayerProbeResult>>[
          usbmuxdFut,
          coreFut,
        ]).timeout(
          overallTimeout,
          onTimeout: () => const <_LayerProbeResult>[
            _LayerProbeResult(ok: false, detail: '전체 프로브 시간 초과'),
            _LayerProbeResult(ok: false, detail: '전체 프로브 시간 초과'),
          ],
        );

    final _LayerProbeResult usbR = results[0];
    final _LayerProbeResult cdR = results[1];
    final bool usbOk = usbR.ok;
    final bool cdOk = cdR.ok;

    final IosConnectivityState state;
    if (usbOk && cdOk) {
      state = IosConnectivityState.bothLayersWork;
    } else if (usbOk && !cdOk) {
      state = IosConnectivityState.usbmuxdOnlyCoreDeviceBroken;
    } else if (!usbOk && cdOk) {
      state = IosConnectivityState.coreDeviceOnly;
    } else {
      state = IosConnectivityState.neitherLayerReachable;
    }

    return IosDeviceConnectivityReport(
      state: state,
      usbmuxdReachable: usbOk,
      coreDeviceReachable: cdOk,
      probedAt: DateTime.now(),
      probeDurationMs: DateTime.now().difference(t0).inMilliseconds,
      expectedUdid: expectedUdid,
      usbmuxDetail: usbR.detail,
      coreDeviceDetail: cdR.detail,
    );
  }

  // ─── usbmuxd (Finder/ios-deploy) layer ──────────────────────────────────

  static Future<_LayerProbeResult> _probeUsbmuxdDetailed({
    String? expectedUdid,
  }) async {
    try {
      final ProcessResult r = await Process.run('ioreg', const <String>[
        '-p',
        'IOUSB',
        '-l',
        '-w',
        '0',
      ]);
      if (r.exitCode != 0) {
        return _LayerProbeResult(ok: false, detail: 'ioreg exit ${r.exitCode}');
      }
      final String out = r.stdout.toString();
      final RegExp iphoneNode = RegExp(
        r'"USB Product Name"\s*=\s*"(iPhone|iPad|iPod)',
      );
      if (!iphoneNode.hasMatch(out)) {
        return const _LayerProbeResult(
          ok: false,
          detail: 'ioreg USB 트리에 iPhone/iPad/iPod 제품명 패턴 없음',
        );
      }
      return const _LayerProbeResult(
        ok: true,
        detail: 'ioreg에 Apple 모바일 USB 노드 패턴 감지',
      );
    } catch (e) {
      return _LayerProbeResult(ok: false, detail: 'ioreg 예외: $e');
    }
  }

  // ─── CoreDevice layer ───────────────────────────────────────────────────

  static Future<_LayerProbeResult> _probeCoreDeviceDetailed({
    String? expectedUdid,
  }) async {
    try {
      final ProcessResult r = await Process.run('xcrun', const <String>[
        'devicectl',
        'list',
        'devices',
        '--json-output',
        '-',
      ]);
      final String errTail = r.stderr.toString().trim();
      if (r.exitCode != 0) {
        return _LayerProbeResult(
          ok: false,
          detail:
              'devicectl list exit ${r.exitCode}${errTail.isEmpty ? '' : ' · ${_cap(errTail, 160)}'}',
        );
      }
      final String out = r.stdout.toString();
      final List<CoreDeviceListEntry> devices =
          DeviceTunnelJson.parsePhysicalDevices(out);
      if (devices.isEmpty) {
        return const _LayerProbeResult(
          ok: false,
          detail: 'devicectl JSON에 연결 가능한 물리 iPhone/iPad가 없음',
        );
      }
      final CoreDeviceListEntry? device =
          expectedUdid == null || expectedUdid.isEmpty
          ? devices
                .where((CoreDeviceListEntry d) => d.tunnelConnected)
                .firstOrNull
          : DeviceTunnelJson.findDevice(expectedUdid, out);
      if (device == null) {
        return _LayerProbeResult(
          ok: false,
          detail: expectedUdid == null || expectedUdid.isEmpty
              ? '활성 CoreDevice 터널이 없음'
              : '선택한 기기 UUID/UDID가 devicectl 목록에 없음',
        );
      }
      if (!device.tunnelConnected) {
        return _LayerProbeResult(
          ok: false,
          detail:
              '기기는 등록됐지만 CoreDevice 터널 비활성 · '
              'transport=${device.usbTransport ? 'USB' : 'network/unknown'}',
        );
      }
      return _LayerProbeResult(
        ok: true,
        detail:
            '활성 CoreDevice 터널 확인 · ${device.name} · '
            'transport=${device.usbTransport ? 'USB' : 'network'}',
      );
    } catch (e) {
      return _LayerProbeResult(ok: false, detail: 'devicectl 예외: $e');
    }
  }
}

class _LayerProbeResult {
  const _LayerProbeResult({required this.ok, required this.detail});
  final bool ok;
  final String detail;
}

enum IosConnectivityState {
  /// Both stacks work — devicectl install paths will succeed normally.
  bothLayersWork,

  /// iPhone is plugged in (Finder sees it via lockdownd) but CoreDevice
  /// can't reach it. **This is the case where Delete Fix should skip
  /// devicectl-based methods and use ios-deploy / ideviceinstaller
  /// instead.**
  usbmuxdOnlyCoreDeviceBroken,

  /// CoreDevice tunnel is confirmed active but no USB connection is visible;
  /// this is a real wireless/network connection, not a paired stale record.
  coreDeviceOnly,

  /// Neither layer sees the device. The cable is unplugged, the phone is
  /// off, or this Mac has never been paired with this device.
  neitherLayerReachable,
}

class IosDeviceConnectivityReport {
  const IosDeviceConnectivityReport({
    required this.state,
    required this.usbmuxdReachable,
    required this.coreDeviceReachable,
    required this.probedAt,
    required this.probeDurationMs,
    required this.expectedUdid,
    required this.usbmuxDetail,
    required this.coreDeviceDetail,
  });

  final IosConnectivityState state;
  final bool usbmuxdReachable;
  final bool coreDeviceReachable;
  final DateTime probedAt;
  final int probeDurationMs;
  final String? expectedUdid;

  /// One-line evidence per stack (for job logs).
  final String usbmuxDetail;
  final String coreDeviceDetail;

  /// True iff the auto-pilot should skip CoreDevice / devicectl strategies
  /// and use a lockdownd-path tool (ios-deploy / ideviceinstaller) instead.
  bool get preferLockdowndInstallPath =>
      state == IosConnectivityState.usbmuxdOnlyCoreDeviceBroken;

  /// Extra lines to paste into job logs (Korean labels).
  List<String> verboseLinesKo() => <String>[
    '▌ [연결 스택 진단·상세] 전체 ${probeDurationMs}ms · 목표 CoreDevice UUID=${expectedUdid ?? "—"}',
    '▌ · USB 레이어(ioreg): $usbmuxDetail',
    '▌ · CoreDevice(`devicectl list devices`): $coreDeviceDetail',
  ];

  String oneLineKo() {
    switch (state) {
      case IosConnectivityState.bothLayersWork:
        return '✓ iPhone 연결 OK (lockdownd + CoreDevice 모두 정상)';
      case IosConnectivityState.usbmuxdOnlyCoreDeviceBroken:
        return '⚠ iPhone 은 Finder 에서 보이지만 CoreDevice 가 끊겼음 — '
            'devicectl 우회, ios-deploy 경로 우선';
      case IosConnectivityState.coreDeviceOnly:
        return '✓ 무선 연결됨 (CoreDevice 터널 정상 · USB 미감지)';
      case IosConnectivityState.neitherLayerReachable:
        return '✗ iPhone 이 어느 경로로도 안 보임 — 케이블/잠금/Trust 확인';
    }
  }
}
