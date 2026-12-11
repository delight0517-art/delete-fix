import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ios_wireless_setup_progress.dart';
import 'ui/safe_bottom_sheet.dart';

/// Why wireless preflight stopped — drives the in-app guide copy.
enum IosWirelessSetupReason {
  /// User closed a picker without choosing.
  cancelled,

  /// No iPhone row selected in Delete Fix.
  noPhoneSelected,

  /// devicectl returned zero phones.
  noDevices,

  /// Wireless list on but no network transport rows.
  noWirelessDevices,

  /// Wireless row exists but CoreDevice tunnel not ready.
  tunnelNotReady,

  /// User tapped Wi‑Fi before any scan finished.
  firstTimeGuide,
}

/// Full-screen-style bottom sheet: one-time wireless deploy setup (in-app).
Future<void> showIosWirelessSetupSheet(
  BuildContext context, {
  required IosWirelessSetupReason reason,
  required bool wirelessListEnabled,
  required int totalDeviceCount,
  required int wirelessDeviceCount,
  required int wirelessReadyCount,
  String? selectedDeviceName,
  String? selectedTransportLabel,
  bool selectedIsWireless = false,
  bool selectedTunnelReady = false,
  Future<void> Function()? onEnableWirelessList,
  Future<void> Function()? onRefreshDevices,
}) {
  return DeleteFixBottomSheet.show<void>(
    context: context,
    child: DeleteFixDraggableSheet(
      scrollBuilder: (BuildContext ctx, ScrollController scroll) {
        return _IosWirelessSetupBody(
          scrollController: scroll,
          reason: reason,
          wirelessListEnabled: wirelessListEnabled,
          totalDeviceCount: totalDeviceCount,
          wirelessDeviceCount: wirelessDeviceCount,
          wirelessReadyCount: wirelessReadyCount,
          selectedDeviceName: selectedDeviceName,
          selectedTransportLabel: selectedTransportLabel,
          selectedIsWireless: selectedIsWireless,
          selectedTunnelReady: selectedTunnelReady,
          onEnableWirelessList: onEnableWirelessList,
          onRefreshDevices: onRefreshDevices,
        );
      },
    ),
  );
}

class _IosWirelessSetupBody extends StatefulWidget {
  const _IosWirelessSetupBody({
    required this.scrollController,
    required this.reason,
    required this.wirelessListEnabled,
    required this.totalDeviceCount,
    required this.wirelessDeviceCount,
    required this.wirelessReadyCount,
    this.selectedDeviceName,
    this.selectedTransportLabel,
    this.selectedIsWireless = false,
    this.selectedTunnelReady = false,
    this.onEnableWirelessList,
    this.onRefreshDevices,
  });

  final ScrollController scrollController;
  final IosWirelessSetupReason reason;
  final bool wirelessListEnabled;
  final int totalDeviceCount;
  final int wirelessDeviceCount;
  final int wirelessReadyCount;
  final String? selectedDeviceName;
  final String? selectedTransportLabel;
  final bool selectedIsWireless;
  final bool selectedTunnelReady;
  final Future<void> Function()? onEnableWirelessList;
  final Future<void> Function()? onRefreshDevices;

  @override
  State<_IosWirelessSetupBody> createState() => _IosWirelessSetupBodyState();
}

class _IosWirelessSetupBodyState extends State<_IosWirelessSetupBody> {
  bool _busy = false;
  IosWirelessProgressSnapshot? _progress;

  @override
  void initState() {
    super.initState();
    unawaited(_reloadProgress());
  }

  Future<void> _reloadProgress() async {
    final IosWirelessProgressSnapshot snap =
        await IosWirelessSetupProgress.loadSnapshot(
      wirelessListEnabled: widget.wirelessListEnabled,
      wirelessDeviceCount: widget.wirelessDeviceCount,
      wirelessReadyCount: widget.wirelessReadyCount,
    );
    if (mounted) setState(() => _progress = snap);
  }

  String get _statusHeadline {
    switch (widget.reason) {
      case IosWirelessSetupReason.cancelled:
        return '무선 배포를 중단했어요';
      case IosWirelessSetupReason.noPhoneSelected:
        return '먼저 iPhone을 선택해 주세요';
      case IosWirelessSetupReason.noDevices:
        return 'iPhone이 아직 목록에 없어요';
      case IosWirelessSetupReason.noWirelessDevices:
        return '무선 iPhone이 목록에 없어요';
      case IosWirelessSetupReason.tunnelNotReady:
        return '무선 터널이 아직 준비되지 않았어요';
      case IosWirelessSetupReason.firstTimeGuide:
        return '무선 배포 · 한 번만 설정하면 됩니다';
    }
  }

  String get _statusDetail {
    switch (widget.reason) {
      case IosWirelessSetupReason.cancelled:
        return '아래 단계를 마친 뒤 다시 「무선 배포 (Wi‑Fi)」를 눌러 주세요.';
      case IosWirelessSetupReason.noPhoneSelected:
        return '상단 기기 카드에서 iPhone을 고른 다음 무선 배포를 다시 시도하세요.';
      case IosWirelessSetupReason.noDevices:
        return 'USB로 연결하거나 Xcode에서 Connect via network를 켠 뒤 '
            '「기기 다시 검색」을 눌러 보세요.';
      case IosWirelessSetupReason.noWirelessDevices:
        return 'Delete Fix가 USB만 보고 있을 수 있어요. '
            '무선 목록을 켜고 검색한 뒤, Xcode에서 네트워크 연결을 확인하세요.';
      case IosWirelessSetupReason.tunnelNotReady:
        return 'iPhone 이름은 보이지만 CoreDevice 터널이 아직 안 붙었어요. '
            '잠금 해제·같은 Wi‑Fi·Xcode Devices를 확인하세요.';
      case IosWirelessSetupReason.firstTimeGuide:
        return '같은 Wi‑Fi + Xcode 「Connect via network」 후 '
            'Delete Fix에서 무선 기기를 고르면 USB 없이도 빌드·설치할 수 있어요.';
    }
  }

  Future<void> _runBusy(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      await _reloadProgress();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openXcode() async {
    await Process.run('open', <String>['-a', 'Xcode']);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 6),
        content: Text(
          'Xcode → Window → Devices and Simulators → '
          'iPhone 선택 → Connect via network 체크',
        ),
      ),
    );
  }

  Future<void> _copySteps() async {
    const String text = '''
# Delete Fix — 무선 iPhone 배포 (한 번 설정)

1. iPhone과 Mac을 같은 Wi‑Fi에 연결
2. USB로 한 번 연결 → Xcode → Window → Devices and Simulators
3. iPhone 선택 → 「Connect via network」 체크
4. Delete Fix ⋮ 메뉴 → 「무선(Network) 기기 목록에 포함」 켜기
5. Delete Fix 상단 → 「기기 다시 검색」
6. 기기 목록에서 「무선(Network)」 표시된 iPhone 선택
7. 「무선 배포 (Wi‑Fi)」 버튼으로 빌드·설치
''';
    await Clipboard.setData(const ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('설정 단계를 클립보드에 복사했어요'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool stepWifi = true;
    final bool stepXcode = widget.wirelessDeviceCount > 0 || widget.wirelessReadyCount > 0;
    final bool stepList = widget.wirelessListEnabled;
    final bool stepScan = widget.totalDeviceCount > 0;
    final bool stepPick = widget.selectedDeviceName != null &&
        widget.selectedIsWireless &&
        widget.selectedTunnelReady;
    final bool stepReady = widget.wirelessReadyCount > 0;
    final IosWirelessProgressSnapshot? prog = _progress;
    final int observedDone = prog?.completedObservableSteps ?? 0;

    return Material(
      color: Colors.orange.shade50,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
            child: Row(
              children: <Widget>[
                Icon(Icons.wifi_rounded, color: Colors.deepOrange.shade800, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '무선 배포 설정',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: Colors.deepOrange.shade900,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '닫기',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: widget.scrollController,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.deepOrange.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _statusHeadline,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: Colors.deepOrange.shade900,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _statusDetail,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: Colors.grey.shade800,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '지금 상태: 기기 ${widget.totalDeviceCount}개 · '
                        '무선 ${widget.wirelessDeviceCount}개 · '
                        '무선 준비 ${widget.wirelessReadyCount}개',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey.shade700,
                        ),
                      ),
                      if (widget.selectedDeviceName != null) ...<Widget>[
                        const SizedBox(height: 6),
                        Text(
                          '선택: ${widget.selectedDeviceName} '
                          '(${widget.selectedTransportLabel ?? "?"})'
                          '${widget.selectedTunnelReady ? "" : " · 터널 대기"}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontFamily: 'Menlo',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.deepOrange.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.deepOrange.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Text(
                            '이 Mac 진행: $observedDone/5 단계 확인됨',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: Colors.deepOrange.shade900,
                            ),
                          ),
                          const Spacer(),
                          if (prog?.deploySucceededOnce ?? false)
                            Icon(Icons.verified_rounded,
                                size: 20, color: Colors.green.shade700),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        prog?.pairingMemoryKo ??
                            'Xcode 페어링은 Mac·iPhone이 기억합니다. '
                            'Delete Fix는 목록 설정과 성공 기록만 이 Mac에 저장합니다.',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: Colors.grey.shade800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '한 번만? → USB + Xcode 「Connect via network」는 보통 한 번이면 됩니다. '
                        'iOS 업데이트·Mac 변경·Wi‑Fi가 바뀌면 가끔 다시 필요해요. '
                        'Delete Fix에 별도 버튼은 없습니다.',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: Colors.grey.shade700,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (prog?.lastReadyAt != null) ...<Widget>[
                        const SizedBox(height: 6),
                        Text(
                          '마지막 무선 준비: ${prog!.lastReadyAt!.toLocal().toString().substring(0, 16)}'
                          '${prog.lastReadyDeviceName != null ? ' · ${prog.lastReadyDeviceName}' : ''}',
                          style: TextStyle(
                            fontSize: 10,
                            fontFamily: 'Menlo',
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.blue.shade100),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(Icons.phone_iphone_rounded,
                          size: 20, color: Colors.blue.shade800),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'iPhone에서 누를 것: 처음 USB 연결 시 「이 컴퓨터를 신뢰」만 '
                          '누르면 됩니다. 무선만 쓸 때는 잠금 해제·같은 Wi‑Fi가 중요하고, '
                          'Delete Fix 전용 앱/버튼은 없습니다.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: Colors.blue.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '단계별 설정 (처음 한 번)',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                _StepTile(
                  number: 1,
                  done: stepWifi,
                  title: '같은 Wi‑Fi에 연결',
                  body: 'iPhone과 Mac이 같은 공유기·같은 대역(2.4/5GHz 혼선 주의)에 있어야 합니다. '
                      'VPN·핫스팟이면 끄세요.',
                ),
                _StepTile(
                  number: 2,
                  done: stepXcode,
                  title: 'Xcode에서 Connect via network',
                  body: 'USB로 한 번 연결 → Xcode → Window → Devices and Simulators → '
                      'iPhone 선택 → 「Connect via network」 체크.',
                  trailing: TextButton(
                    onPressed: _busy ? null : () => unawaited(_openXcode()),
                    child: const Text('Xcode 열기'),
                  ),
                ),
                _StepTile(
                  number: 3,
                  done: stepList,
                  title: 'Delete Fix · 무선 기기 목록 켜기',
                  body: '⋮ 더보기 메뉴 → 「무선(Network) 기기 목록에 포함」. '
                      '꺼져 있으면 무선 iPhone이 안 보입니다.',
                  trailing: widget.wirelessListEnabled
                      ? Chip(
                          label: const Text('켜짐'),
                          backgroundColor: Colors.green.shade50,
                        )
                      : FilledButton.tonal(
                          onPressed: _busy || widget.onEnableWirelessList == null
                              ? null
                              : () => unawaited(
                                    _runBusy(widget.onEnableWirelessList!),
                                  ),
                          child: const Text('무선 목록 켜기'),
                        ),
                ),
                _StepTile(
                  number: 4,
                  done: stepScan,
                  title: '기기 다시 검색',
                  body: 'iPhone 탭 상단 기기 카드의 새로고침 또는 ⋮ → 기기 다시 검색. '
                      '목록에 「무선(Network)」이 보여야 합니다.',
                  trailing: FilledButton(
                    onPressed: _busy || widget.onRefreshDevices == null
                        ? null
                        : () => unawaited(_runBusy(widget.onRefreshDevices!)),
                    child: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('다시 검색'),
                  ),
                ),
                _StepTile(
                  number: 5,
                  done: stepPick,
                  title: '무선 iPhone 선택',
                  body: '기기 목록에서 USB가 아닌 「무선(Network)」 행을 탭해 선택하세요.',
                ),
                _StepTile(
                  number: 6,
                  done: stepReady,
                  title: '무선 배포 (Wi‑Fi) 버튼',
                  body: '프로젝트 카드 또는 폰에 깔린 앱 카드에서 다시 누르면 '
                      '빌드·설치가 시작됩니다. RAM이 부족하면 Terminal을 제안합니다.',
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => unawaited(_copySteps()),
                      icon: const Icon(Icons.content_copy_rounded, size: 18),
                      label: const Text('단계 복사'),
                    ),
                    if (widget.onEnableWirelessList != null &&
                        !widget.wirelessListEnabled)
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => unawaited(
                                  _runBusy(widget.onEnableWirelessList!),
                                ),
                        child: const Text('3단계: 무선 목록'),
                      ),
                    if (widget.onRefreshDevices != null)
                      FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : () => unawaited(
                                  _runBusy(widget.onRefreshDevices!),
                                ),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('4단계: 기기 검색'),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '버튼을 눌렀는데 아무 반응이 없었나요? '
                  '무선 목록 켜기·기기 검색은 몇 초 걸릴 수 있어요. '
                  '이 화면에서 「다시 검색」 후 무선 배포를 다시 시도하세요.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: Colors.grey.shade700,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({
    required this.number,
    required this.done,
    required this.title,
    required this.body,
    this.trailing,
  });

  final int number;
  final bool done;
  final String title;
  final String body;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          CircleAvatar(
            radius: 14,
            backgroundColor:
                done ? Colors.green.shade100 : Colors.orange.shade100,
            child: done
                ? Icon(Icons.check_rounded,
                    size: 18, color: Colors.green.shade800)
                : Text(
                    '$number',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: Colors.deepOrange.shade900,
                      fontSize: 13,
                    ),
                  ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: Colors.grey.shade800,
                  ),
                ),
                if (trailing != null) ...<Widget>[
                  const SizedBox(height: 6),
                  trailing!,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
