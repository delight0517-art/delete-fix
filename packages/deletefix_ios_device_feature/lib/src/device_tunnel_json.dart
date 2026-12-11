import 'dart:convert';

/// Shared CoreDevice `devicectl list devices --json-output` tunnel parsing.
class DeviceTunnelJson {
  DeviceTunnelJson._();

  static List<CoreDeviceListEntry> parsePhysicalDevices(String stdout) {
    try {
      final Map<String, dynamic> parsed =
          jsonDecode(stdout) as Map<String, dynamic>;
      final List<dynamic> raw =
          (parsed['result']?['devices'] as List<dynamic>?) ?? const <dynamic>[];
      final List<CoreDeviceListEntry> out = <CoreDeviceListEntry>[];
      for (final dynamic row in raw) {
        if (row is! Map<String, dynamic>) continue;
        if (!isPhysicalIos(row)) continue;
        final CoreDeviceListEntry? e = _entryFromJson(row);
        if (e != null) out.add(e);
      }
      return out;
    } catch (_) {
      return const <CoreDeviceListEntry>[];
    }
  }

  static bool selectedIdTunnelReady(String selectedId, String stdout) {
    return findDevice(selectedId, stdout)?.tunnelConnected ?? false;
  }

  static CoreDeviceListEntry? findDevice(String selectedId, String stdout) {
    for (final CoreDeviceListEntry e in parsePhysicalDevices(stdout)) {
      if (e.matchesId(selectedId)) return e;
    }
    return null;
  }

  static CoreDeviceListEntry? _entryFromJson(Map<String, dynamic> json) {
    final String id = _deviceIdFromJson(json);
    if (id.trim().isEmpty) return null;
    final hardware = json['hardwareProperties'] as Map<String, dynamic>?;
    final device = json['deviceProperties'] as Map<String, dynamic>?;
    final connection = json['connectionProperties'] as Map<String, dynamic>?;
    final String pairing =
        (connection?['pairingState'] as String?)?.trim().toLowerCase() ?? '';
    final String transport =
        (connection?['transportType'] as String?)?.trim().toLowerCase() ?? '';
    final String boot =
        (device?['bootState'] as String?)?.trim().toLowerCase() ?? '';
    final String dt =
        (hardware?['deviceType'] as String?)?.trim().toLowerCase() ?? '';
    return CoreDeviceListEntry(
      identifier: id,
      hardwareUdid: (hardware?['udid'] as String?) ?? '',
      name:
          (device?['name'] as String?) ??
          (hardware?['marketingName'] as String?) ??
          'iPhone',
      tunnelConnected: _isTunnelConnected(json),
      paired: pairing == 'paired' || pairing.contains('pair'),
      usbTransport: transport.contains('wired') || transport.contains('usb'),
      booted: boot == 'booted' || boot.isEmpty,
      deviceType: dt,
    );
  }

  static String _deviceIdFromJson(Map<String, dynamic> json) {
    final hardware = json['hardwareProperties'] as Map<String, dynamic>?;
    return (json['identifier'] as String?) ??
        (hardware?['udid'] as String?) ??
        '';
  }

  static bool isPhysicalIos(Map<String, dynamic> json) {
    final hardware = json['hardwareProperties'] as Map<String, dynamic>?;
    final String r =
        (hardware?['reality'] as String?)?.trim().toLowerCase() ?? '';
    if (r.contains('simulat')) return false;
    final String dt = (hardware?['deviceType'] as String?)?.toLowerCase() ?? '';
    if (dt.contains('iphone') || dt.contains('ipad') || dt.contains('ipod')) {
      return true;
    }
    final String p = (hardware?['platform'] as String?)?.toLowerCase() ?? '';
    if (p.contains('iphone') || p.contains('ipados') || p.contains('ios')) {
      return true;
    }
    return r == 'physical';
  }

  static bool _isTunnelConnected(Map<String, dynamic> json) {
    final connection = json['connectionProperties'] as Map<String, dynamic>?;
    final String s =
        (connection?['tunnelState'] as String?)?.trim().toLowerCase() ?? '';
    if (s == 'connected' || s == 'available') return true;
    final String t =
        (connection?['transportType'] as String?)?.trim().toLowerCase() ?? '';
    final bool usb = t.contains('wired') || t.contains('usb');
    if (s.isEmpty && usb) return true;
    return false;
  }
}

/// One row from `devicectl list devices --json-output`.
class CoreDeviceListEntry {
  const CoreDeviceListEntry({
    required this.identifier,
    this.hardwareUdid = '',
    required this.name,
    required this.tunnelConnected,
    required this.paired,
    required this.usbTransport,
    required this.booted,
    required this.deviceType,
  });

  final String identifier;
  final String hardwareUdid;
  final String name;
  final bool tunnelConnected;
  final bool paired;
  final bool usbTransport;
  final bool booted;
  final String deviceType;

  bool matchesId(String id) => identifier == id || hardwareUdid == id;

  bool get isDeployable =>
      identifier.trim().isNotEmpty &&
      paired &&
      (tunnelConnected || usbTransport);
}
