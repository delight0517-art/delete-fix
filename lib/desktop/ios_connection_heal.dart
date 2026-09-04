import 'dart:io';

import 'devicectl_cli.dart';

/// Finder shows the phone, but `devicectl device info apps` can flake when the
/// CoreDevice tunnel is cold. Short probe + list refresh warms the stack.
class IosConnectionHeal {
  IosConnectionHeal._();

  static Future<void> heal(
    String deviceId, {
    Duration listTimeout = const Duration(seconds: 12),
    Duration detailsTimeout = const Duration(seconds: 12),
  }) async {
    if (!Platform.isMacOS || deviceId.trim().isEmpty) return;
    try {
      await DevicectlCli.run(
        const <String>['list', 'devices'],
        timeout: listTimeout,
      );
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 600));
    try {
      await DevicectlCli.run(
        <String>[
          'device',
          'info',
          'details',
          '--device',
          deviceId.trim(),
        ],
        timeout: detailsTimeout,
      );
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }

  /// Right after macOS login, CoreDevice often lists iPhones but
  /// `tunnelState` is not ready yet — Xcode's Devices window warms the stack.
  /// We run the same light [heal] probes for a few UUIDs, then the caller should
  /// `list devices` again.
  static Future<void> warmTunnelCandidates(Iterable<String> coreDeviceUuids) async {
    int n = 0;
    for (final String raw in coreDeviceUuids) {
      final String id = raw.trim();
      if (id.isEmpty) continue;
      if (n >= 3) break;
      await heal(
        id,
        listTimeout: const Duration(seconds: 10),
        detailsTimeout: const Duration(seconds: 10),
      );
      n++;
    }
  }
}
