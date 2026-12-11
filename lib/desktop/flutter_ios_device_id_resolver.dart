import 'dart:convert';
import 'dart:io';

/// Flutter `flutter devices` uses identifiers that often **differ** from
/// `devicectl list devices` CoreDevice UUIDs. Without mapping, `flutter install`
/// says "No supported devices found" while `devicectl install` still works.
class FlutterIosDeviceIdResolver {
  FlutterIosDeviceIdResolver._();

  static String _normId(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-f0-9]'), '');

  /// Parses `flutter devices --machine` stdout (JSON array).
  static List<Map<String, dynamic>> parseMachineJson(String stdout) {
    try {
      final Object? decoded = jsonDecode(stdout);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {}
    return <Map<String, dynamic>>[];
  }

  /// Returns a Flutter device `id` suitable for `flutter install -d`, or null.
  static String? pickFlutterDeviceId({
    required List<Map<String, dynamic>> flutterDevices,
    required String coreDeviceId,
    String? deviceNameHint,
  }) {
    if (coreDeviceId.trim().isEmpty) return null;
    final String targetNorm = _normId(coreDeviceId);
    final List<Map<String, dynamic>> iosPhysical = flutterDevices.where((Map<String, dynamic> d) {
      final String platform = (d['targetPlatform'] as String? ?? '').toLowerCase();
      final bool emulator = d['emulator'] == true;
      return platform.contains('ios') && !emulator;
    }).toList();

    if (iosPhysical.isEmpty) return null;

    for (final Map<String, dynamic> d in iosPhysical) {
      final String id = (d['id'] as String?) ?? '';
      if (id.isEmpty) continue;
      if (id == coreDeviceId) return id;
      if (_normId(id) == targetNorm) return id;
      // Partial overlap (some tools shorten UDIDs).
      if (targetNorm.length >= 16 &&
          (_normId(id).contains(targetNorm) || targetNorm.contains(_normId(id)))) {
        return id;
      }
    }

    if (deviceNameHint != null && deviceNameHint.trim().isNotEmpty) {
      final String hint = deviceNameHint.trim().toLowerCase();
      final List<Map<String, dynamic>> named = iosPhysical
          .where((Map<String, dynamic> d) =>
              ((d['name'] as String?) ?? '').toLowerCase().contains(hint))
          .toList();
      if (named.length == 1) {
        return named.first['id'] as String?;
      }
    }

    if (iosPhysical.length == 1) {
      return iosPhysical.first['id'] as String?;
    }
    return null;
  }

  /// When UDIDs diverge, Flutter sometimes exposes exactly one physical iPhone.
  /// iOS Simulator rows from `flutter devices --machine` (`emulator: true`).
  static List<Map<String, dynamic>> iosSimulatorsFromMachine(
    List<Map<String, dynamic>> flutterDevices,
  ) =>
      flutterDevices.where((Map<String, dynamic> d) {
        final String platform =
            (d['targetPlatform'] as String? ?? '').toLowerCase();
        return platform.contains('ios') && d['emulator'] == true;
      }).toList();

  static String? pickIosSimulatorId({
    required List<Map<String, dynamic>> flutterDevices,
    String? preferId,
    String? nameHint,
  }) {
    final List<Map<String, dynamic>> sims =
        iosSimulatorsFromMachine(flutterDevices);
    if (sims.isEmpty) return null;
    final String? pref = preferId?.trim();
    if (pref != null && pref.isNotEmpty) {
      for (final Map<String, dynamic> d in sims) {
        if ((d['id'] as String?) == pref) return pref;
      }
    }
    if (nameHint != null && nameHint.trim().isNotEmpty) {
      final String hint = nameHint.trim().toLowerCase();
      final List<Map<String, dynamic>> named = sims
          .where((Map<String, dynamic> d) =>
              ((d['name'] as String?) ?? '').toLowerCase().contains(hint))
          .toList();
      if (named.length == 1) return named.first['id'] as String?;
    }
    if (sims.length == 1) return sims.first['id'] as String?;
    return sims.first['id'] as String?;
  }

  static String? pickSingleIosPhysicalId(
    List<Map<String, dynamic>> flutterDevices,
  ) {
    final List<Map<String, dynamic>> iosPhysical =
        flutterDevices.where((Map<String, dynamic> d) {
      final String platform =
          (d['targetPlatform'] as String? ?? '').toLowerCase();
      final bool emulator = d['emulator'] == true;
      return platform.contains('ios') && !emulator;
    }).toList();
    if (iosPhysical.length == 1) {
      return iosPhysical.first['id'] as String?;
    }
    return null;
  }

  static Future<String?> resolveFlutterInstallDeviceId({
    required String flutterExecutable,
    required String coreDeviceId,
    String? deviceNameHint,
    void Function(String line)? log,
  }) async {
    try {
      final ProcessResult r = await Process.run(
        flutterExecutable,
        const <String>['devices', '--machine'],
        environment: Platform.environment,
      );
      final String out = r.stdout.toString();
      if (r.exitCode != 0) {
        final String err = r.stderr.toString().trim();
        final String brief = out.trim();
        log?.call(
          '▌ flutter devices 조회 실패 (exit ${r.exitCode}) — '
          '${err.isNotEmpty ? err : (brief.length > 220 ? brief.substring(0, 220) : brief)}',
        );
        return null;
      }
      final List<Map<String, dynamic>> list = parseMachineJson(out);
      final int physicalIos = list.where((Map<String, dynamic> d) {
        final String platform =
            (d['targetPlatform'] as String? ?? '').toLowerCase();
        final bool emulator = d['emulator'] == true;
        return platform.contains('ios') && !emulator;
      }).length;
      log?.call('▌ flutter devices --machine: 실물 iOS 기기 $physicalIos대 (전체 ${list.length}행)');
      String? picked = pickFlutterDeviceId(
        flutterDevices: list,
        coreDeviceId: coreDeviceId,
        deviceNameHint: deviceNameHint,
      );
      picked ??= pickSingleIosPhysicalId(list);
      if (picked != null && picked != coreDeviceId) {
        log?.call(
          '▌ Flutter 기기 ID 매핑: devicectl `$coreDeviceId` → flutter `$picked`',
        );
      }
      return picked;
    } catch (e) {
      log?.call('▌ Flutter 기기 ID 조회 예외: $e');
      return null;
    }
  }
}
