import 'dart:convert';

/// Maps adb serial / device label → `flutter install -d` id from
/// `flutter devices --machine`.
abstract final class FlutterAndroidDeviceIdResolver {
  FlutterAndroidDeviceIdResolver._();

  static List<Map<String, dynamic>> parseMachineJson(String stdout) {
    try {
      final Object? decoded = jsonDecode(stdout);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {}
    return <Map<String, dynamic>>[];
  }

  /// Returns a Flutter device id for [adbSerial], or null when ambiguous.
  static String? pickFlutterDeviceId({
    required List<Map<String, dynamic>> flutterDevices,
    required String adbSerial,
    String? deviceNameHint,
  }) {
    final String serial = adbSerial.trim();
    if (serial.isEmpty) return null;

    final List<Map<String, dynamic>> androidPhysical = flutterDevices
        .where((Map<String, dynamic> d) {
          final String platform =
              (d['targetPlatform'] as String? ?? '').toLowerCase();
          final bool emulator = d['emulator'] == true;
          return platform.contains('android') && !emulator;
        })
        .toList();

    if (androidPhysical.isEmpty) return null;

    for (final Map<String, dynamic> d in androidPhysical) {
      final String id = (d['id'] as String?) ?? '';
      if (id == serial) return id;
    }

    if (deviceNameHint != null && deviceNameHint.trim().isNotEmpty) {
      final String hint = deviceNameHint.trim().toLowerCase();
      final List<Map<String, dynamic>> named = androidPhysical
          .where((Map<String, dynamic> d) =>
              ((d['name'] as String?) ?? '').toLowerCase().contains(hint))
          .toList();
      if (named.length == 1) {
        return named.first['id'] as String?;
      }
    }

    if (androidPhysical.length == 1) {
      return androidPhysical.first['id'] as String?;
    }

    return null;
  }
}
