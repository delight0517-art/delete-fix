import 'dart:async';
import 'dart:io';

import 'devicectl_cli.dart';
import 'device_connection_monitor.dart';
import 'device_tunnel_json.dart';
import 'ios_connection_heal.dart';
import 'ios_device_connectivity_probe.dart';
import 'jobs.dart';
import 'silent_log.dart';

/// Outcome of a bounded self-check when the UI says disconnected.
enum DeviceLinkSelfHealOutcome {
  skippedBusy,
  skippedCooldown,
  skippedNoDevice,
  /// Free RAM is critically low. Running self-heal under memory pressure
  /// (which spawns more devicectl/dart subprocesses) tends to amplify the
  /// pressure until macOS kills Delete Fix. Skip and wait for headroom.
  skippedLowRam,
  /// The run() body exceeded the wall-clock budget. Treat as "still
  /// disconnected" for the caller, but visible separately in the log so
  /// we know which arm hung.
  hardTimeout,
  notNeededAlreadyConnected,
  restoredTunnel,
  stillDisconnected,
}

class DeviceLinkSelfHealResult {
  const DeviceLinkSelfHealResult({
    required this.outcome,
    required this.detailKo,
    this.requestFullDeviceRefresh = false,
  });

  final DeviceLinkSelfHealOutcome outcome;
  final String detailKo;
  final bool requestFullDeviceRefresh;
}

/// Diagnoses **false disconnects** (Finder/USB OK, CoreDevice tunnel cold) and
/// warms the stack before the user taps refresh.
class DeviceLinkSelfHeal {
  DeviceLinkSelfHeal._();

  static DateTime? _lastRunAt;
  static int _attemptsThisEpisode = 0;
  static DateTime? _lastLowRamSkipLogAt;
  static const Duration _cooldown = Duration(seconds: 40);
  static const int _maxAttemptsPerEpisode = 4;
  // Wall-clock budget for the entire run() body. Without this, devicectl
  // calls under memory pressure have been observed to hang for **6+
  // minutes** (real production log: 23:00:53 → 23:07:01), pinning RAM
  // until macOS jetsam-kills Delete Fix. 45s is generous enough for a
  // healthy heal yet tight enough to avoid the death spiral.
  static const Duration _hardRunTimeout = Duration(seconds: 45);
  // Below this much free RAM, skip self-heal entirely. Self-heal itself
  // spawns devicectl + heal subprocesses, each consuming 50-150MB, so
  // running it during a memory emergency makes things strictly worse.
  static const int _minFreeRamMbToAttempt = 500;

  /// Reset when the link is healthy again.
  static void onLinkConnected() {
    _attemptsThisEpisode = 0;
  }

  /// Run probe → heal → re-list. Safe to call from background timers.
  /// Wrapped with a RAM gate (skip when memory is critically low) and a
  /// 45-second hard wall-clock timeout (force-return rather than hang).
  static Future<DeviceLinkSelfHealResult> run({
    required String deviceId,
    bool force = false,
  }) async {
    final String id = deviceId.trim();
    if (id.isEmpty) {
      return const DeviceLinkSelfHealResult(
        outcome: DeviceLinkSelfHealOutcome.skippedNoDevice,
        detailKo: '선택된 iPhone UUID 없음',
      );
    }
    if (JobController.instance.suspendBackgroundDevicectl ||
        JobController.instance.hasRunningIosHeavyContention) {
      return const DeviceLinkSelfHealResult(
        outcome: DeviceLinkSelfHealOutcome.skippedBusy,
        detailKo: 'iOS 설치·빌드 작업 중 — 연결 자동 복구 대기',
      );
    }
    if (!force) {
      final DateTime? last = _lastRunAt;
      if (last != null && DateTime.now().difference(last) < _cooldown) {
        return const DeviceLinkSelfHealResult(
          outcome: DeviceLinkSelfHealOutcome.skippedCooldown,
          detailKo: '자동 연결 검열 쿨다운 중',
        );
      }
      if (_attemptsThisEpisode >= _maxAttemptsPerEpisode) {
        return const DeviceLinkSelfHealResult(
          outcome: DeviceLinkSelfHealOutcome.skippedCooldown,
          detailKo: '이번 끊김 구간에서 자동 복구 시도 한도 도달',
        );
      }
    }

    // RAM gate — skip if running self-heal would just make jetsam more
    // likely. This is a *new* guard added 2026-05; prior versions would
    // happily spawn devicectl subprocesses with <100MB free RAM and the
    // Mac would kill Delete Fix mid-heal.
    final int? freeRamMb = await _freeRamMb();
    if (freeRamMb != null && freeRamMb < _minFreeRamMbToAttempt) {
      final DateTime now = DateTime.now();
      if (_lastLowRamSkipLogAt == null ||
          now.difference(_lastLowRamSkipLogAt!) >
              const Duration(minutes: 5)) {
        _lastLowRamSkipLogAt = now;
        await SilentLog.info(
          'device_link_self_heal_skipped_low_ram',
          'free=${freeRamMb}MB threshold=${_minFreeRamMbToAttempt}MB device=$id',
        );
      }
      return DeviceLinkSelfHealResult(
        outcome: DeviceLinkSelfHealOutcome.skippedLowRam,
        detailKo:
            'RAM 부족 ($freeRamMb MB) — 메모리 회복까지 자동 연결 복구 대기',
      );
    }

    _lastRunAt = DateTime.now();
    _attemptsThisEpisode++;

    // Hard wall-clock timeout. If anything inside the body hangs (devicectl
    // under memory pressure has been observed to block for 6+ minutes),
    // we return a "hardTimeout" result so the caller can move on and the
    // next minute's invocation can try fresh instead of stacking on top
    // of a stuck heal.
    return _runImpl(id).timeout(
      _hardRunTimeout,
      onTimeout: () {
        unawaited(SilentLog.info(
          'device_link_self_heal_hard_timeout',
          'budget=${_hardRunTimeout.inSeconds}s device=$id '
              'attempts=$_attemptsThisEpisode',
        ));
        return DeviceLinkSelfHealResult(
          outcome: DeviceLinkSelfHealOutcome.hardTimeout,
          detailKo:
              '자동 연결 복구가 ${_hardRunTimeout.inSeconds}초 안에 끝나지 않아 '
              '강제 종료했어요. RAM·USB 확인 후 「새로 고침」을 다시 눌러 주세요.',
        );
      },
    );
  }

  static Future<DeviceLinkSelfHealResult> _runImpl(String id) async {
    try {
      await SilentLog.info('device_link_self_heal_start', 'device=$id');

      if (await probeTunnelReadyJson(id)) {
        onLinkConnected();
        return const DeviceLinkSelfHealResult(
          outcome: DeviceLinkSelfHealOutcome.notNeededAlreadyConnected,
          detailKo: 'CoreDevice 터널이 이미 정상',
        );
      }

      final IosDeviceConnectivityReport stack =
          await IosDeviceConnectivityProbe.probe(expectedUdid: id);

      if (stack.state == IosConnectivityState.neitherLayerReachable) {
        await SilentLog.info(
          'device_link_self_heal_real_disconnect',
          stack.oneLineKo(),
        );
        return DeviceLinkSelfHealResult(
          outcome: DeviceLinkSelfHealOutcome.stillDisconnected,
          detailKo: stack.oneLineKo(),
        );
      }

      await IosConnectionHeal.heal(id);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (await probeTunnelReadyJson(id)) {
        onLinkConnected();
        await SilentLog.info('device_link_self_heal_ok', 'after=heal_pass1');
        return const DeviceLinkSelfHealResult(
          outcome: DeviceLinkSelfHealOutcome.restoredTunnel,
          detailKo: '자동 복구: CoreDevice 터널이 다시 잡혔습니다',
          requestFullDeviceRefresh: true,
        );
      }

      if (stack.state == IosConnectivityState.usbmuxdOnlyCoreDeviceBroken ||
          stack.state == IosConnectivityState.bothLayersWork) {
        await IosConnectionHeal.warmTunnelCandidates(<String>[id]);
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (await probeTunnelReadyJson(id)) {
          onLinkConnected();
          await SilentLog.info('device_link_self_heal_ok', 'after=warm_tunnel');
          return const DeviceLinkSelfHealResult(
            outcome: DeviceLinkSelfHealOutcome.restoredTunnel,
            detailKo: '자동 복구: USB는 정상 · CoreDevice 터널 웜업 완료',
            requestFullDeviceRefresh: true,
          );
        }
      }

      await SilentLog.info(
        'device_link_self_heal_fail',
        '${stack.oneLineKo()} · attempts=$_attemptsThisEpisode',
      );
      return DeviceLinkSelfHealResult(
        outcome: DeviceLinkSelfHealOutcome.stillDisconnected,
        detailKo: 'Mac·폰은 물리적으로 연결된 것으로 보이나 CoreDevice 터널이 '
            '아직 준비되지 않았습니다.\n'
            '▌ ${stack.oneLineKo()}\n'
            '▌ 케이블 직결·잠금 해제 후 상단 「새로 고침」을 눌러 주세요.',
      );
    } catch (e, st) {
      await SilentLog.error('device_link_self_heal_error', e, stackTrace: st);
      return DeviceLinkSelfHealResult(
        outcome: DeviceLinkSelfHealOutcome.stillDisconnected,
        detailKo: '자동 연결 검열 중 오류: $e',
      );
    }
  }

  /// Quick free-RAM probe (vm_stat pages free × 4096 / 1MB). Returns null
  /// if vm_stat fails — caller treats null as "unknown, proceed" so the
  /// gate never blocks indefinitely on a probe failure.
  static Future<int?> _freeRamMb() async {
    try {
      final ProcessResult r = await Process.run('vm_stat', const <String>[])
          .timeout(const Duration(seconds: 2));
      if (r.exitCode != 0) return null;
      final String out = r.stdout.toString();
      final RegExpMatch? freeM = RegExp(r'Pages free:\s+(\d+)').firstMatch(out);
      if (freeM == null) return null;
      final int? pages = int.tryParse(freeM.group(1)!);
      if (pages == null) return null;
      // vm_stat page size is normally 4096; if the header is present use it.
      int pageSize = 4096;
      final RegExpMatch? sz =
          RegExp(r'page size of (\d+)\s+bytes').firstMatch(out);
      if (sz != null) {
        pageSize = int.tryParse(sz.group(1)!) ?? 4096;
      }
      return (pages * pageSize / (1024 * 1024)).round();
    } catch (_) {
      return null;
    }
  }

  /// JSON `devicectl list devices` — same rules as [DeviceConnectionMonitor].
  static Future<bool> probeTunnelReadyJson(String deviceId) async {
    try {
      final result = await DevicectlCli.run(
        const <String>['list', 'devices', '--json-output', '-'],
        timeout: const Duration(seconds: 20),
      );
      if (result.exitCode != 0) return false;
      return DeviceTunnelJson.selectedIdTunnelReady(
        deviceId.trim(),
        result.stdout.toString(),
      );
    } catch (_) {
      return false;
    }
  }
}

/// Listens to [DeviceConnectionMonitor] and runs [DeviceLinkSelfHeal] on false
/// disconnects (USB/Finder OK, red pill wrong).
class DeviceLinkSelfHealCoordinator {
  DeviceLinkSelfHealCoordinator._();

  static final DeviceLinkSelfHealCoordinator instance =
      DeviceLinkSelfHealCoordinator._();

  DeviceConnectionMonitor? _monitor;
  Future<void> Function()? _refreshDevices;
  void Function(String messageKo)? _snack;
  bool _healInFlight = false;
  DeviceLinkStatus? _lastObservedStatus;

  void attach({
    required DeviceConnectionMonitor monitor,
    required Future<void> Function() refreshDevices,
    void Function(String messageKo)? showSnackKo,
  }) {
    detach();
    _monitor = monitor;
    _refreshDevices = refreshDevices;
    _snack = showSnackKo;
    _lastObservedStatus = monitor.status;
    monitor.addListener(_onMonitor);
  }

  void detach() {
    _monitor?.removeListener(_onMonitor);
    _monitor = null;
    _refreshDevices = null;
    _snack = null;
    _healInFlight = false;
    _lastObservedStatus = null;
  }

  /// After a full device scan still shows red — run self-heal once.
  Future<void> nudgeIfDisconnected() async {
    final DeviceConnectionMonitor? m = _monitor;
    if (m == null || m.status != DeviceLinkStatus.disconnected) return;
    final String? id = m.deviceId;
    if (id == null || id.isEmpty) return;
    await _runHeal(m, id);
  }

  void _onMonitor() {
    final DeviceConnectionMonitor? m = _monitor;
    if (m == null) return;
    final DeviceLinkStatus status = m.status;
    final DeviceLinkStatus? prev = _lastObservedStatus;
    _lastObservedStatus = status;

    if (status == DeviceLinkStatus.connected) {
      DeviceLinkSelfHeal.onLinkConnected();
      return;
    }
    if (status != DeviceLinkStatus.disconnected) return;
    if (prev == DeviceLinkStatus.disconnected) return;
    final String? id = m.deviceId;
    if (id == null || id.isEmpty) return;
    unawaited(_runHeal(m, id));
  }

  Future<void> _runHeal(DeviceConnectionMonitor monitor, String id) async {
    if (_healInFlight) return;
    _healInFlight = true;
    monitor.beginSelfHeal();
    try {
      final DeviceLinkSelfHealResult r = await DeviceLinkSelfHeal.run(
        deviceId: id,
      );
      switch (r.outcome) {
        case DeviceLinkSelfHealOutcome.restoredTunnel:
        case DeviceLinkSelfHealOutcome.notNeededAlreadyConnected:
          monitor.markConnected(name: monitor.deviceName);
          _snack?.call(r.detailKo);
          if (r.requestFullDeviceRefresh) {
            await _refreshDevices?.call();
          }
        case DeviceLinkSelfHealOutcome.stillDisconnected:
        case DeviceLinkSelfHealOutcome.hardTimeout:
          if (_attemptsLowEnoughForSnack(r)) {
            _snack?.call(r.detailKo);
          }
        case DeviceLinkSelfHealOutcome.skippedLowRam:
          // User asked to stop the low-RAM snackbar entirely — stay silent.
          break;
        case DeviceLinkSelfHealOutcome.skippedBusy:
        case DeviceLinkSelfHealOutcome.skippedCooldown:
        case DeviceLinkSelfHealOutcome.skippedNoDevice:
          break;
      }
    } finally {
      monitor.endSelfHeal();
      _healInFlight = false;
    }
  }

  bool _attemptsLowEnoughForSnack(DeviceLinkSelfHealResult r) =>
      r.outcome == DeviceLinkSelfHealOutcome.stillDisconnected;
}
