import 'dart:convert';
import 'dart:io';

import 'devicectl_cli.dart';

/// Hardware UDID for lockdownd / ios-deploy / idevicesyslog — distinct from
/// CoreDevice UUID (`devicectl list` `identifier`).
abstract final class IphoneHardwareUdidResolver {
  IphoneHardwareUdidResolver._();

  static Future<String?> resolveFromCoreDeviceUuid(
    String coreDeviceUuid, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final String target = coreDeviceUuid.trim();
    if (target.isEmpty) return null;
    try {
      final ProcessResult r = await DevicectlCli.run(
        const <String>['list', 'devices', '--json-output', '-'],
        timeout: timeout,
      );
      if (r.exitCode != 0) return null;
      return _udidFromListJson(r.stdout.toString(), target);
    } catch (_) {
      return null;
    }
  }

  static String? _udidFromListJson(String stdout, String target) {
    try {
      final Map<String, dynamic> data =
          jsonDecode(stdout) as Map<String, dynamic>;
      for (final dynamic row
          in (data['result']?['devices'] as List<dynamic>?) ?? const <dynamic>[]) {
        if (row is! Map<String, dynamic>) continue;
        if ((row['identifier'] as String?)?.trim() != target) continue;
        final Map<String, dynamic>? hw =
            row['hardwareProperties'] as Map<String, dynamic>?;
        final String udid = (hw?['udid'] as String?)?.trim() ?? '';
        if (_looksLikeHardwareUdid(udid)) return udid;
      }
    } catch (_) {}
    return null;
  }

  static bool _looksLikeHardwareUdid(String udid) {
    return RegExp(r'^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$').hasMatch(udid);
  }

  /// Test hook for JSON parsing without calling devicectl.
  static String? udidFromListJsonForTest(String stdout, String coreDeviceUuid) =>
      _udidFromListJson(stdout, coreDeviceUuid);
}
