import 'package:flutter/material.dart';

import 'ios_wireless_setup_sheet.dart';

/// Transport row for [IosWirelessDeploy.prepare] (from devicectl list).
class IosDeviceTransportRow {
  const IosDeviceTransportRow({
    required this.identifier,
    required this.name,
    required this.isUsbTransport,
    required this.isTunnelConnected,
    required this.transportLabelKo,
  });

  final String identifier;
  final String name;
  final bool isUsbTransport;
  final bool isTunnelConnected;
  final String transportLabelKo;

  bool get isWireless => !isUsbTransport;
}

/// Result of wireless preflight — use [ready] for install pipeline.
class IosWirelessDeployReady {
  const IosWirelessDeployReady({
    required this.deviceId,
    required this.deviceName,
    required this.usedWirelessTransport,
  });

  final String deviceId;
  final String deviceName;
  final bool usedWirelessTransport;
}

sealed class IosWirelessDeployResult {
  const IosWirelessDeployResult();
}

class IosWirelessDeployOk extends IosWirelessDeployResult {
  const IosWirelessDeployOk(this.ready);
  final IosWirelessDeployReady ready;
}

class IosWirelessDeployBlocked extends IosWirelessDeployResult {
  const IosWirelessDeployBlocked(this.reason);
  final IosWirelessSetupReason reason;
}

/// Host callbacks so setup UI can refresh live device rows.
class IosWirelessDeployHost {
  const IosWirelessDeployHost({
    required this.context,
    required this.getDevices,
    required this.selectedDeviceId,
    required this.showWirelessInList,
    required this.enableWirelessList,
    required this.refreshDevices,
    required this.selectDevice,
  });

  final BuildContext context;
  final List<IosDeviceTransportRow> Function() getDevices;
  final String? selectedDeviceId;
  final bool showWirelessInList;
  final Future<void> Function() enableWirelessList;
  final Future<void> Function() refreshDevices;
  final void Function(String deviceId) selectDevice;

  Future<List<IosDeviceTransportRow>> reloadDevices() async {
    await refreshDevices();
    return getDevices();
  }

  IosDeviceTransportRow? get selected {
    final String? id = selectedDeviceId;
    if (id == null) return null;
    for (final IosDeviceTransportRow d in getDevices()) {
      if (d.identifier == id) return d;
    }
    return null;
  }

  int get wirelessCount =>
      getDevices().where((IosDeviceTransportRow d) => d.isWireless).length;

  int get wirelessReadyCount => getDevices()
      .where((IosDeviceTransportRow d) => d.isWireless && d.isTunnelConnected)
      .length;

  Future<void> showSetupSheet(IosWirelessSetupReason reason) async {
    if (!context.mounted) return;
    final IosDeviceTransportRow? sel = selected;
    await showIosWirelessSetupSheet(
      context,
      reason: reason,
      wirelessListEnabled: showWirelessInList,
      totalDeviceCount: getDevices().length,
      wirelessDeviceCount: wirelessCount,
      wirelessReadyCount: wirelessReadyCount,
      selectedDeviceName: sel?.name,
      selectedTransportLabel: sel?.transportLabelKo,
      selectedIsWireless: sel?.isWireless ?? false,
      selectedTunnelReady: sel?.isTunnelConnected ?? false,
      onEnableWirelessList: enableWirelessList,
      onRefreshDevices: refreshDevices,
    );
  }
}

/// Shared wireless deploy preflight for iPhone tab (projects + installed apps).
abstract final class IosWirelessDeploy {
  IosWirelessDeploy._();

  /// Opens the full setup guide (⋮ menu or help).
  static Future<void> showSetupGuide(IosWirelessDeployHost host) =>
      host.showSetupSheet(IosWirelessSetupReason.firstTimeGuide);

  static Future<IosWirelessDeployResult> prepare(
    IosWirelessDeployHost host,
  ) async {
    final BuildContext context = host.context;
    if (!context.mounted) {
      return const IosWirelessDeployBlocked(IosWirelessSetupReason.cancelled);
    }

    if (host.selectedDeviceId == null && host.getDevices().isEmpty) {
      await host.showSetupSheet(IosWirelessSetupReason.noPhoneSelected);
      return const IosWirelessDeployBlocked(IosWirelessSetupReason.noPhoneSelected);
    }

    List<IosDeviceTransportRow> rows = host.getDevices();
    bool listShowsWireless = host.showWirelessInList;

    IosDeviceTransportRow? selected = host.selected;

    Future<List<IosDeviceTransportRow>> wirelessRows() async {
      if (!listShowsWireless) {
        await host.enableWirelessList();
        listShowsWireless = true;
        rows = await host.reloadDevices();
      }
      return rows.where((IosDeviceTransportRow d) => d.isWireless).toList();
    }

    if (selected != null &&
        selected.isWireless &&
        selected.isTunnelConnected) {
      return IosWirelessDeployOk(
        IosWirelessDeployReady(
          deviceId: selected.identifier,
          deviceName: selected.name,
          usedWirelessTransport: true,
        ),
      );
    }

    if (selected != null && selected.isUsbTransport) {
      final String? pick = await _showUsbSelectedDialog(
        context,
        deviceName: selected.name,
        onOpenGuide: () => host.showSetupSheet(
          IosWirelessSetupReason.firstTimeGuide,
        ),
      );
      if (!context.mounted) {
        return const IosWirelessDeployBlocked(IosWirelessSetupReason.cancelled);
      }
      if (pick == null) {
        return const IosWirelessDeployBlocked(IosWirelessSetupReason.cancelled);
      }
      if (pick == 'usb_continue') {
        return IosWirelessDeployOk(
          IosWirelessDeployReady(
            deviceId: selected.identifier,
            deviceName: selected.name,
            usedWirelessTransport: false,
          ),
        );
      }
    }

    if (host.getDevices().isEmpty) {
      await host.showSetupSheet(IosWirelessSetupReason.noDevices);
      return const IosWirelessDeployBlocked(IosWirelessSetupReason.noDevices);
    }

    final List<IosDeviceTransportRow> wireless = await wirelessRows();
    if (!context.mounted) {
      return const IosWirelessDeployBlocked(IosWirelessSetupReason.cancelled);
    }

    if (wireless.isEmpty) {
      await host.showSetupSheet(IosWirelessSetupReason.noWirelessDevices);
      return const IosWirelessDeployBlocked(
        IosWirelessSetupReason.noWirelessDevices,
      );
    }

    final List<IosDeviceTransportRow> ready = wireless
        .where((IosDeviceTransportRow d) => d.isTunnelConnected)
        .toList();
    final List<IosDeviceTransportRow> pool =
        ready.isNotEmpty ? ready : wireless;

    if (pool.length == 1) {
      final IosDeviceTransportRow d = pool.first;
      if (!d.isTunnelConnected) {
        await host.showSetupSheet(IosWirelessSetupReason.tunnelNotReady);
        return const IosWirelessDeployBlocked(
          IosWirelessSetupReason.tunnelNotReady,
        );
      }
      host.selectDevice(d.identifier);
      return IosWirelessDeployOk(
        IosWirelessDeployReady(
          deviceId: d.identifier,
          deviceName: d.name,
          usedWirelessTransport: true,
        ),
      );
    }

    final IosDeviceTransportRow? picked =
        await _showWirelessPicker(context, pool);
    if (!context.mounted || picked == null) {
      return const IosWirelessDeployBlocked(IosWirelessSetupReason.cancelled);
    }
    if (!picked.isTunnelConnected) {
      await host.showSetupSheet(IosWirelessSetupReason.tunnelNotReady);
      return const IosWirelessDeployBlocked(
        IosWirelessSetupReason.tunnelNotReady,
      );
    }
    host.selectDevice(picked.identifier);
    return IosWirelessDeployOk(
      IosWirelessDeployReady(
        deviceId: picked.identifier,
        deviceName: picked.name,
        usedWirelessTransport: true,
      ),
    );
  }

  static Future<String?> _showUsbSelectedDialog(
    BuildContext context, {
    required String deviceName,
    required VoidCallback onOpenGuide,
  }) {
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('무선 배포'),
        content: Text(
          '지금 선택된 기기는 USB입니다: $deviceName\n\n'
          'Wi‑Fi 무선 배포는 Xcode에서 '
          '「Connect via network」가 켜진 iPhone을 선택해야 합니다.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              onOpenGuide();
            },
            child: const Text('설정 안내'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'usb_continue'),
            child: const Text('USB로 계속'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'wireless'),
            child: const Text('무선 기기 고르기'),
          ),
        ],
      ),
    );
  }

  static Future<IosDeviceTransportRow?> _showWirelessPicker(
    BuildContext context,
    List<IosDeviceTransportRow> devices,
  ) {
    return showModalBottomSheet<IosDeviceTransportRow>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                '무선 iPhone 선택',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '「무선(Network)」만 Wi‑Fi 배포에 쓸 수 있어요. '
                '안 보이면 설정 안내(단계 1–4)를 먼저 진행하세요.',
                style: TextStyle(fontSize: 12, height: 1.35),
              ),
            ),
            const SizedBox(height: 8),
            for (final IosDeviceTransportRow d in devices)
              ListTile(
                leading: Icon(
                  d.isTunnelConnected
                      ? Icons.wifi_rounded
                      : Icons.wifi_off_rounded,
                  color: d.isTunnelConnected
                      ? Colors.teal.shade700
                      : Colors.orange.shade800,
                ),
                title: Text(d.name),
                subtitle: Text(
                  '${d.transportLabelKo}'
                  '${d.isTunnelConnected ? '' : ' · 터널 대기 — 설정 안내 참고'}',
                ),
                enabled: d.isTunnelConnected,
                onTap: d.isTunnelConnected
                    ? () => Navigator.pop(ctx, d)
                    : null,
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
