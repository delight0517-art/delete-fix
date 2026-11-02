import 'devicectl_cli.dart';
import 'device_tunnel_json.dart';

/// Resolves CoreDevice UUID from `devicectl list` when the iPhone tab has no
/// selection but a phone is plugged in (paired / available / connected).
class CoreDeviceUuidResolver {
  CoreDeviceUuidResolver._();

  /// Live `devicectl list devices --json-output` → best physical iPhone UUID.
  static Future<CoreDeviceUuidPick?> pickBest({
    String? preferId,
    bool usbFirst = true,
    Duration timeout = const Duration(seconds: 22),
  }) async {
    try {
      final result = await DevicectlCli.run(const <String>[
        'list',
        'devices',
        '--json-output',
        '-',
      ], timeout: timeout);
      if (result.exitCode != 0) return null;
      return pickBestFromListJson(
        result.stdout.toString(),
        preferId: preferId,
        usbFirst: usbFirst,
      );
    } catch (_) {
      return null;
    }
  }

  static CoreDeviceUuidPick? pickBestFromListJson(
    String stdout, {
    String? preferId,
    bool usbFirst = true,
  }) {
    final List<CoreDeviceListEntry> rows =
        DeviceTunnelJson.parsePhysicalDevices(stdout);
    if (rows.isEmpty) return null;

    final String? pref = preferId?.trim();
    if (pref != null && pref.isNotEmpty) {
      for (final CoreDeviceListEntry e in rows) {
        if (e.identifier == pref && e.isDeployable) {
          return CoreDeviceUuidPick(
            identifier: e.identifier,
            name: e.name,
            source: CoreDeviceUuidPickSource.preferredListed,
            tunnelConnected: e.tunnelConnected,
            usbTransport: e.usbTransport,
          );
        }
      }
    }

    int score(CoreDeviceListEntry e) {
      var s = 0;
      if (e.tunnelConnected) s += 100;
      if (e.paired) s += 40;
      if (usbFirst && e.usbTransport) s += 30;
      if (e.booted) s += 10;
      if (e.deviceType.contains('iphone')) s += 5;
      return s;
    }

    final List<CoreDeviceListEntry> deployable = rows
        .where((CoreDeviceListEntry e) => e.isDeployable)
        .toList();
    if (deployable.isEmpty) return null;

    deployable.sort((CoreDeviceListEntry a, CoreDeviceListEntry b) {
      final int d = score(b).compareTo(score(a));
      if (d != 0) return d;
      return a.name.compareTo(b.name);
    });

    final CoreDeviceListEntry best = deployable.first;
    return CoreDeviceUuidPick(
      identifier: best.identifier,
      name: best.name,
      source: pref == null || pref.isEmpty
          ? CoreDeviceUuidPickSource.autoListed
          : CoreDeviceUuidPickSource.autoListedFallback,
      tunnelConnected: best.tunnelConnected,
      usbTransport: best.usbTransport,
    );
  }
}

enum CoreDeviceUuidPickSource {
  preferredListed,
  autoListed,
  autoListedFallback,
}

class CoreDeviceUuidPick {
  const CoreDeviceUuidPick({
    required this.identifier,
    required this.name,
    required this.source,
    required this.tunnelConnected,
    required this.usbTransport,
  });

  final String identifier;
  final String name;
  final CoreDeviceUuidPickSource source;
  final bool tunnelConnected;
  final bool usbTransport;

  String logLineKo() {
    final String src = switch (source) {
      CoreDeviceUuidPickSource.preferredListed => '선택/기억 UUID',
      CoreDeviceUuidPickSource.autoListed => 'devicectl 목록 자동',
      CoreDeviceUuidPickSource.autoListedFallback => 'USB 미선택 · devicectl 자동',
    };
    final String transport = usbTransport ? 'USB' : '무선';
    final String tunnel = tunnelConnected ? '터널 OK' : '터널 웜업 필요';
    return '$src · $transport · $name · $identifier ($tunnel)';
  }
}
