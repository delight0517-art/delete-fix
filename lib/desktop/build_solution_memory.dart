import 'dart:convert';
import 'dart:io';

import 'silent_log.dart';

/// Persists which automatic fix worked for a failure **pattern** so the next
/// occurrence applies remembered strategies first (not the same retry).
class BuildSolutionMemory {
  BuildSolutionMemory._();

  static const String patternEmbeddedBinaryFamily =
      'ios_embedded_binary_bundle_family';
  static const String patternInstallStuck = 'ios_devicectl_install_stuck';
  static const String patternMirrorInstallStall = 'ios_mirror_path_install_stall';
  static const String patternDiskFull = 'mac_disk_full_enospc';
  static const String patternIosSwiftSdkMismatch = 'ios_swift_sdk_api_mismatch';
  static const String patternDartNullableMismatch = 'dart_nullable_type_mismatch';

  static const String solutionDartNullableWiden = 'dart_declared_type_widen';

  static const String solutionFamilyBundlePatch =
      'sibling_family_bundle_id_patch';
  static const String solutionInstallTimeoutRetry =
      'devicectl_timeout_retry';
  static const String solutionShortPathInstall = 'short_path_install';
  static const String solutionFlutterInstall = 'flutter_install_deploy';
  static const String solutionIosDeploy = 'ios_deploy_cli';
  static const String solutionUninstallThenInstall = 'uninstall_then_install';
  static const String solutionWakeDevice = 'wake_device_connection';
  static const String solutionWaitParallel = 'wait_parallel_install_clear';
  static const String solutionDeveloperCacheClean =
      'developer_cache_cleanup';
  static const String solutionSwiftSdkSourcePatch =
      'ios_swift_sdk_source_patch';

  static String get _path {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/Delete Fix/build_solution_memory.json';
  }

  static Map<String, _PatternMemory> _cache = <String, _PatternMemory>{};
  static bool _loaded = false;

  static Future<void> bootstrap() async {
    if (_loaded) return;
    _loaded = true;
    final File f = File(_path);
    if (!await f.exists()) return;
    try {
      final Object? decoded = jsonDecode(await f.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      for (final MapEntry<String, dynamic> e in decoded.entries) {
        if (e.value is! Map<String, dynamic>) continue;
        _cache[e.key] = _PatternMemory.fromJson(e.value as Map<String, dynamic>);
      }
    } catch (_) {
      _cache = <String, _PatternMemory>{};
    }
  }

  static Future<String?> preferredSolution(String patternId) async {
    await bootstrap();
    final _PatternMemory? p = _cache[patternId];
    if (p == null || p.bestStrategy == null) return null;
    return p.bestStrategy;
  }

  static Future<int> successCount(String patternId) async {
    await bootstrap();
    final _PatternMemory? p = _cache[patternId];
    if (p == null || p.bestStrategy == null) return 0;
    return p.strategyWins[p.bestStrategy] ?? 0;
  }

  /// Strategies that worked before for [patternId], highest wins first.
  static Future<List<String>> strategyOrderByMemory(String patternId) async {
    await bootstrap();
    final _PatternMemory? p = _cache[patternId];
    if (p == null || p.strategyWins.isEmpty) return <String>[];
    final List<MapEntry<String, int>> ranked =
        p.strategyWins.entries.toList()
          ..sort((MapEntry<String, int> a, MapEntry<String, int> b) =>
              b.value.compareTo(a.value));
    return ranked.map((MapEntry<String, int> e) => e.key).toList();
  }

  static Future<void> recordSuccess({
    required String patternId,
    required String solutionId,
    String? noteKo,
  }) async {
    await bootstrap();
    final _PatternMemory prev =
        _cache[patternId] ?? _PatternMemory.empty();
    final Map<String, int> wins = Map<String, int>.from(prev.strategyWins);
    wins[solutionId] = (wins[solutionId] ?? 0) + 1;
    _cache[patternId] = _PatternMemory(
      strategyWins: wins,
      lastSuccessAt: DateTime.now(),
      noteKo: noteKo ?? prev.noteKo,
    );
    await _persist();
    await SilentLog.info(
      'build_solution_memory',
      'pattern=$patternId solution=$solutionId wins=${wins[solutionId]}',
    );
  }

  static Future<String> formatSummaryForLog() async {
    await bootstrap();
    if (_cache.isEmpty) {
      return '▌ (저장된 자동 복구 기억 없음 — 성공 시 여기에 쌓입니다)';
    }
    final StringBuffer b = StringBuffer('▌ ─── Delete Fix 자동 복구 기억 ───');
    final List<MapEntry<String, _PatternMemory>> sorted =
        _cache.entries.toList()
          ..sort(
            (MapEntry<String, _PatternMemory> a,
                    MapEntry<String, _PatternMemory> b) =>
                (b.value.totalWins).compareTo(a.value.totalWins),
          );
    for (final MapEntry<String, _PatternMemory> e in sorted.take(8)) {
      b.writeln();
      b.write(
        '▌ · ${e.key} → ${e.value.bestStrategy ?? "?"} '
        '(${e.value.totalWins}회)',
      );
    }
    return b.toString();
  }

  static Future<void> _persist() async {
    final File f = File(_path);
    try {
      await f.parent.create(recursive: true);
      final Map<String, Object?> out = <String, Object?>{};
      for (final MapEntry<String, _PatternMemory> e in _cache.entries) {
        out[e.key] = e.value.toJson();
      }
      await f.writeAsString(jsonEncode(out));
    } catch (_) {
      // Non-fatal.
    }
  }
}

class _PatternMemory {
  _PatternMemory({
    required this.strategyWins,
    this.lastSuccessAt,
    this.noteKo,
  });

  factory _PatternMemory.empty() =>
      _PatternMemory(strategyWins: <String, int>{});

  factory _PatternMemory.fromJson(Map<String, dynamic> json) {
    final Map<String, int> wins = <String, int>{};
    final Object? raw = json['strategyWins'] ?? json['solutionId'];
    if (raw is Map<String, dynamic>) {
      for (final MapEntry<String, dynamic> e in raw.entries) {
        wins[e.key] = (e.value as num?)?.toInt() ?? 0;
      }
    } else if (json['solutionId'] is String) {
      wins[json['solutionId'] as String] =
          (json['successCount'] as num?)?.toInt() ?? 1;
    }
    return _PatternMemory(
      strategyWins: wins,
      lastSuccessAt: DateTime.tryParse(json['lastSuccessAt'] as String? ?? ''),
      noteKo: json['noteKo'] as String?,
    );
  }

  final Map<String, int> strategyWins;
  final DateTime? lastSuccessAt;
  final String? noteKo;

  int get totalWins =>
      strategyWins.values.fold<int>(0, (int a, int b) => a + b);

  String? get bestStrategy {
    if (strategyWins.isEmpty) return null;
    final List<MapEntry<String, int>> ranked =
        strategyWins.entries.toList()
          ..sort((MapEntry<String, int> a, MapEntry<String, int> b) =>
              b.value.compareTo(a.value));
    return ranked.first.key;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'strategyWins': strategyWins,
        'lastSuccessAt': lastSuccessAt?.toIso8601String(),
        if (noteKo != null) 'noteKo': noteKo,
      };
}
