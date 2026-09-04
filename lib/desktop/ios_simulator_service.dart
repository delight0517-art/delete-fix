import 'dart:io';

import 'flutter_ios_device_id_resolver.dart';

/// Lists and boots iOS Simulators via Flutter CLI + `open -a Simulator`.
class IosSimulatorService {
  IosSimulatorService._();

  static Future<List<FlutterSimulatorDevice>> listSimulators({
    String? flutterExecutable,
  }) async {
    final String flutter = flutterExecutable ?? 'flutter';
    try {
      final ProcessResult r = await Process.run(
        flutter,
        const <String>['devices', '--machine'],
        environment: Platform.environment,
      );
      if (r.exitCode != 0) return const <FlutterSimulatorDevice>[];
      final List<Map<String, dynamic>> raw =
          FlutterIosDeviceIdResolver.parseMachineJson(r.stdout.toString());
      final List<FlutterSimulatorDevice> out = <FlutterSimulatorDevice>[];
      for (final Map<String, dynamic> d in raw) {
        final String platform =
            (d['targetPlatform'] as String? ?? '').toLowerCase();
        if (!platform.contains('ios')) continue;
        if (d['emulator'] != true) continue;
        final String id = (d['id'] as String?)?.trim() ?? '';
        if (id.isEmpty) continue;
        out.add(
          FlutterSimulatorDevice(
            id: id,
            name: (d['name'] as String?)?.trim() ?? 'iOS Simulator',
          ),
        );
      }
      return out;
    } catch (_) {
      return const <FlutterSimulatorDevice>[];
    }
  }

  /// Opens Simulator.app (idempotent).
  static Future<void> openSimulatorApp() async {
    if (!Platform.isMacOS) return;
    try {
      await Process.run('open', const <String>['-a', 'Simulator']);
    } catch (_) {}
  }

  /// Best-effort boot of [deviceId] (Flutter simulator UDID).
  static Future<bool> bootSimulator(String deviceId) async {
    final String id = deviceId.trim();
    if (id.isEmpty || !Platform.isMacOS) return false;
    await openSimulatorApp();
    try {
      final ProcessResult r = await Process.run(
        'xcrun',
        <String>['simctl', 'boot', id],
        environment: Platform.environment,
      );
      if (r.exitCode == 0) return true;
      final String err = '${r.stderr}$r.stdout'.toLowerCase();
      if (err.contains('already booted') || err.contains('current state: booted')) {
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<FlutterSimulatorDevice?> pickBestSimulator({
    String? preferId,
    String? flutterExecutable,
  }) async {
    final List<FlutterSimulatorDevice> sims = await listSimulators(
      flutterExecutable: flutterExecutable,
    );
    if (sims.isEmpty) return null;
    final String? pref = preferId?.trim();
    if (pref != null && pref.isNotEmpty) {
      for (final FlutterSimulatorDevice s in sims) {
        if (s.id == pref) return s;
      }
    }
    return sims.first;
  }
}

class FlutterSimulatorDevice {
  const FlutterSimulatorDevice({required this.id, required this.name});

  final String id;
  final String name;
}
