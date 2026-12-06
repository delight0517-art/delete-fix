import 'dart:convert';
import 'dart:io';

import 'mac_disk_space_recovery.dart';

/// One row from `devicectl device info apps` (developer builds on the phone).
class IphoneInstalledDevApp {
  const IphoneInstalledDevApp({
    required this.name,
    required this.bundleIdentifier,
    required this.version,
    required this.removable,
  });

  final String name;
  final String bundleIdentifier;
  final String version;
  final bool removable;
}

/// Storage-related facts from a connected iPhone (best-effort via devicectl).
class IphoneStorageSnapshot {
  const IphoneStorageSnapshot({
    required this.deviceName,
    required this.marketingName,
    required this.totalStorageBytes,
    required this.developerApps,
    required this.errors,
    this.screenViewingUrl,
  });

  final String? deviceName;
  final String? marketingName;
  final int? totalStorageBytes;
  final List<IphoneInstalledDevApp> developerApps;
  final List<String> errors;

  /// Opens this device in Xcode (Devices window) when present.
  final String? screenViewingUrl;
}

/// Reads iPhone capacity + installed developer apps via `xcrun devicectl`.
class IphoneStorageProbe {
  IphoneStorageProbe._();

  static Future<IphoneStorageSnapshot> fetch(String deviceId) async {
    final List<String> errors = <String>[];
    if (!Platform.isMacOS || deviceId.trim().isEmpty) {
      return const IphoneStorageSnapshot(
        deviceName: null,
        marketingName: null,
        totalStorageBytes: null,
        developerApps: <IphoneInstalledDevApp>[],
        errors: <String>['macOS + 연결된 기기 ID 필요'],
      );
    }

    final Map<String, dynamic> details =
        await _runJson(errors, <String>[
      'devicectl',
      'device',
      'info',
      'details',
      '--device',
      deviceId.trim(),
      '--json-output',
      '-',
    ]);

    final Map<String, dynamic>? result =
        details['result'] as Map<String, dynamic>?;
    final Map<String, dynamic>? hw =
        result?['hardwareProperties'] as Map<String, dynamic>?;
    final Map<String, dynamic>? props =
        result?['deviceProperties'] as Map<String, dynamic>?;

    final int? total = (hw?['internalStorageCapacity'] as num?)?.toInt();
    final String? name = props?['name'] as String?;
    final String? marketing = hw?['marketingName'] as String?;
    final String? screenUrl = props?['screenViewingURL'] as String?;

    final Map<String, dynamic> appsJson =
        await _runJson(errors, <String>[
      'devicectl',
      'device',
      'info',
      'apps',
      '--device',
      deviceId.trim(),
      '--json-output',
      '-',
    ]);
    final List<IphoneInstalledDevApp> devApps =
        _parseDeveloperApps(appsJson);

    return IphoneStorageSnapshot(
      deviceName: name,
      marketingName: marketing,
      totalStorageBytes: total,
      developerApps: devApps,
      errors: errors,
      screenViewingUrl: screenUrl,
    );
  }

  static List<IphoneInstalledDevApp> _parseDeveloperApps(
    Map<String, dynamic> json,
  ) {
    final List<dynamic> raw =
        (json['result']?['apps'] as List<dynamic>?) ?? const <dynamic>[];
    final List<IphoneInstalledDevApp> out = <IphoneInstalledDevApp>[];
    for (final dynamic a in raw) {
      if (a is! Map<String, dynamic>) continue;
      if (a['builtByDeveloper'] != true) continue;
      final String? bundle = a['bundleIdentifier'] as String?;
      final String? appName = a['name'] as String?;
      if (bundle == null || bundle.isEmpty) continue;
      out.add(
        IphoneInstalledDevApp(
          name: appName ?? bundle,
          bundleIdentifier: bundle,
          version: '${a['version'] ?? '?'} (${a['bundleVersion'] ?? '?'})',
          removable: a['removable'] == true,
        ),
      );
    }
    out.sort(
      (IphoneInstalledDevApp a, IphoneInstalledDevApp b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return out;
  }

  static Future<Map<String, dynamic>> _runJson(
    List<String> errors,
    List<String> args,
  ) async {
    try {
      final ProcessResult r = await Process.run('xcrun', args);
      if (r.exitCode != 0) {
        errors.add('${args.join(' ')} → exit ${r.exitCode}');
        return const <String, dynamic>{};
      }
      final dynamic parsed = jsonDecode(r.stdout.toString());
      if (parsed is Map<String, dynamic>) return parsed;
    } catch (e) {
      errors.add('${args.take(3).join(' ')} → $e');
    }
    return const <String, dynamic>{};
  }

  /// Human-readable lines for job logs / failure hints (Korean).
  static Future<void> appendReportToLog(
    void Function(String line) log, {
    required String deviceId,
  }) async {
    final IphoneStorageSnapshot snap = await fetch(deviceId);
    log('');
    log('▌ ─── 연결된 iPhone 저장 공간 (Delete Fix 조회) ───');
    if (snap.deviceName != null) {
      log('▌ 기기: **${snap.deviceName}**'
          '${snap.marketingName != null ? ' · ${snap.marketingName}' : ''}');
    }
    if (snap.totalStorageBytes != null) {
      log(
        '▌ 내장 용량: **${MacDiskSpaceRecovery.formatBytesKo(snap.totalStorageBytes!)}** '
        '(전체)',
      );
    }
    log(
      '▌ ⚠ Apple API는 **남은 용량·앱별 용량**을 Mac에서 바로 주지 않습니다. '
      '폰에서 **설정 → 일반 → iPhone 저장 공간**을 열어 확인·삭제하세요.',
    );
    if (snap.developerApps.isNotEmpty) {
      log(
        '▌ 이 Mac에서 설치한 개발 앱 **${snap.developerApps.length}개** '
        '(용량 큰 순은 폰 설정에서 확인):',
      );
      for (final IphoneInstalledDevApp a in snap.developerApps.take(12)) {
        log('▌   · ${a.name} — `${a.bundleIdentifier}`');
      }
      if (snap.developerApps.length > 12) {
        log('▌   · … 외 ${snap.developerApps.length - 12}개');
      }
      log(
        '▌ 오래된 테스트 빌드·Duplicate 앱을 지우면 폰·Mac 빌드 모두 여유가 납니다.',
      );
    }
    for (final String e in snap.errors.take(3)) {
      log('▌ ⚠ $e');
    }
    log('▌ ─────────────────────────────────────────');
  }
}

/// Parses `--device <id>` or `▌ 기기: <id>` (CoreDevice UUID or 25-char Hardware UDID)
/// from job log lines.
String? inferDeviceIdFromJobLogLines(List<String> log) {
  final RegExp flagRe = RegExp(
    r'--device\s+([0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}|[0-9A-Fa-f]{16}))',
  );
  final RegExp markerRe = RegExp(
    r'▌\s*기기:\s*([0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}|[0-9A-Fa-f]{16}))',
  );
  for (final String line in log) {
    final RegExpMatch? m = flagRe.firstMatch(line) ?? markerRe.firstMatch(line);
    if (m != null) return m.group(1);
  }
  return null;
}
