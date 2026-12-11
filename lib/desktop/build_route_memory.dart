import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'jobs.dart';
import 'project_ios_install_script.dart';
import 'project_rebuild_script.dart';
import 'self_heal_remedy_ledger.dart';
import 'silent_log.dart';

/// Per-project **build route learning** — remembers which install path worked,
/// how long it took, and picks verified routes before Delete Fix fallbacks.
abstract final class BuildRouteMemory {
  BuildRouteMemory._();

  static const String capability = 'build_route_memory';
  static const String storeDirName = 'build_route_memory';

  static String get _storeRoot {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Logs/Delete Fix/$storeDirName';
  }

  static String _profilePath({
    required String projectRoot,
    required String bundleId,
  }) {
    final String key = SelfHealRemedyLedger.projectKey(projectRoot);
    final String safeBundle =
        bundleId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return '$_storeRoot/${key}_$safeBundle.json';
  }

  /// Lists routes that exist for this project and can run in external Terminal.
  static Future<List<BuildRouteCandidate>> discoverTerminalCandidates({
    required String projectRoot,
    required String bundleId,
    required bool flutter,
  }) async {
    final List<BuildRouteCandidate> out = <BuildRouteCandidate>[];
    if (!flutter) {
      final ProjectRebuildRoute? rebuild =
          await ProjectRebuildScript.resolveNativeIosDeviceRoute(projectRoot);
      if (rebuild != null) {
        out.add(BuildRouteCandidate(
          id: BuildRouteId.projectSelfHealInstall,
          labelKo: '프로젝트 self-heal (${rebuild.labelKo})',
          terminalCapable: true,
          rebuildRoute: rebuild,
        ));
      }
      final String? installRel =
          ProjectIosInstallScript.findRelativePathSync(projectRoot);
      if (installRel != null) {
        out.add(BuildRouteCandidate(
          id: BuildRouteId.projectInstallScript,
          labelKo: '프로젝트 설치 ($installRel)',
          terminalCapable: true,
          installScriptRel: installRel,
        ));
      }
      out.add(const BuildRouteCandidate(
        id: BuildRouteId.deletefixNativeTerminal,
        labelKo: 'Delete Fix 네이티브 xcodebuild',
        terminalCapable: true,
      ));
    } else {
      final String? installRel =
          ProjectIosInstallScript.findRelativePathSync(projectRoot);
      if (installRel != null) {
        out.add(BuildRouteCandidate(
          id: BuildRouteId.projectInstallScript,
          labelKo: '프로젝트 설치 ($installRel)',
          terminalCapable: true,
          installScriptRel: installRel,
        ));
      }
      out.add(const BuildRouteCandidate(
        id: BuildRouteId.deletefixFlutterTerminal,
        labelKo: 'Delete Fix Flutter Terminal',
        terminalCapable: true,
      ));
    }
    return out;
  }

  /// Rank candidates using collected success/time stats; primary first.
  static Future<BuildRoutePlan> planForTerminal({
    required String projectRoot,
    required String bundleId,
    required bool flutter,
  }) async {
    final BuildRouteProfile? profile = await loadProfile(
      projectRoot: projectRoot,
      bundleId: bundleId,
    );
    final List<BuildRouteCandidate> candidates =
        await discoverTerminalCandidates(
      projectRoot: projectRoot,
      bundleId: bundleId,
      flutter: flutter,
    );
    final List<({BuildRouteCandidate c, double score})> ranked =
        <({BuildRouteCandidate c, double score})>[];
    for (final BuildRouteCandidate c in candidates) {
      ranked.add((
        c: c,
        score: _scoreRoute(profile?.routes[c.id.name], c.id),
      ));
    }
    ranked.sort((a, b) => b.score.compareTo(a.score));
    final BuildRouteCandidate primary = ranked.first.c;
    final List<BuildRouteCandidate> fallbacks = ranked
        .skip(1)
        .map((e) => e.c)
        .where((BuildRouteCandidate c) => c.id != primary.id)
        .toList();
    return BuildRoutePlan(
      primary: primary,
      fallbacks: fallbacks,
      profile: profile,
    );
  }

  static double _scoreRoute(BuildRouteStats? stats, BuildRouteId id) {
    if (stats == null) {
      return switch (id) {
        BuildRouteId.projectSelfHealInstall => 120,
        BuildRouteId.projectInstallScript => 90,
        BuildRouteId.deletefixNativeTerminal => 40,
        BuildRouteId.deletefixFlutterTerminal => 40,
      };
    }
    final int attempts = stats.successCount + stats.failureCount;
    final double rate =
        attempts == 0 ? 0 : stats.successCount / attempts;
    var score = rate * 100 + stats.successCount * 6 - stats.failureCount * 10;
    if (stats.verified) score += 50;
    if (stats.lastSuccessAt != null) {
      final Duration age = DateTime.now().difference(stats.lastSuccessAt!);
      if (age.inDays < 3) {
        score += 25;
      } else if (age.inDays < 14) {
        score += 10;
      }
    }
    if (stats.avgSuccessWallSec != null && stats.avgSuccessWallSec! < 120) {
      score += 15;
    }
    return score;
  }

  @visibleForTesting
  static double scoreRouteForTest(BuildRouteStats? stats, BuildRouteId id) =>
      _scoreRoute(stats, id);

  static Future<BuildRouteProfile?> loadProfile({
    required String projectRoot,
    required String bundleId,
  }) async {
    final File f = File(_profilePath(
      projectRoot: projectRoot,
      bundleId: bundleId,
    ));
    if (!await f.exists()) return null;
    try {
      final Object? decoded = jsonDecode(await f.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return BuildRouteProfile.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  static Future<void> recordOutcome({
    required String projectRoot,
    required String bundleId,
    required BuildRouteId routeId,
    required bool succeeded,
    required int wallSec,
    int exitCode = 0,
    String? failureSignature,
  }) async {
    final String root = projectRoot.trim();
    if (root.isEmpty || bundleId.trim().isEmpty) return;

    final BuildRouteProfile prev = await loadProfile(
          projectRoot: root,
          bundleId: bundleId,
        ) ??
        BuildRouteProfile(
          projectRoot: root,
          bundleId: bundleId.trim(),
        );

    final Map<String, BuildRouteStats> routes =
        Map<String, BuildRouteStats>.from(prev.routes);
    final BuildRouteStats old = routes[routeId.name] ??
        BuildRouteStats(routeId: routeId.name);

    BuildRouteStats next;
    if (succeeded) {
      final int sc = old.successCount + 1;
      final int totalSec = old.successWallSecSum + wallSec;
      next = BuildRouteStats(
        routeId: routeId.name,
        successCount: sc,
        failureCount: old.failureCount,
        lastSuccessAt: DateTime.now(),
        lastFailureAt: old.lastFailureAt,
        successWallSecSum: totalSec,
        lastWallSec: wallSec,
        lastExitCode: exitCode,
        lastFailureSignature: old.lastFailureSignature,
        verified: (sc >= 2 && old.failureCount <= sc) ||
            (sc >= 1 && old.failureCount == 0),
      );
    } else {
      next = BuildRouteStats(
        routeId: routeId.name,
        successCount: old.successCount,
        failureCount: old.failureCount + 1,
        lastSuccessAt: old.lastSuccessAt,
        lastFailureAt: DateTime.now(),
        successWallSecSum: old.successWallSecSum,
        lastWallSec: wallSec,
        lastExitCode: exitCode,
        lastFailureSignature: failureSignature,
        verified: old.verified && old.successCount >= 2,
      );
    }
    routes[routeId.name] = next;

    final BuildRouteProfile profile = BuildRouteProfile(
      projectRoot: root,
      bundleId: bundleId.trim(),
      routes: routes,
      preferredRouteId: succeeded ? routeId.name : prev.preferredRouteId,
      lastRouteId: routeId.name,
      updatedAt: DateTime.now(),
    );
    await _persist(profile);
    await SilentLog.info(
      'build_route_memory',
      'record ${routeId.name} ok=$succeeded wall=${wallSec}s '
      'success=${next.successCount} fail=${next.failureCount}',
    );
  }

  static Future<void> _persist(BuildRouteProfile profile) async {
    final Directory dir = Directory(_storeRoot);
    if (!await dir.exists()) await dir.create(recursive: true);
    await File(_profilePath(
      projectRoot: profile.projectRoot,
      bundleId: profile.bundleId,
    )).writeAsString(
      '${jsonEncode(profile.toJson())}\n',
      flush: true,
    );
  }

  static List<String> formatPlanLinesKo(BuildRoutePlan plan) {
    final List<String> lines = <String>[
      '▌ Delete Fix · 빌드 경로 학습 (route memory)',
    ];
    final BuildRouteStats? pref = plan.profile?.routes[plan.primary.id.name];
    if (pref != null && pref.successCount > 0) {
      lines.add(
        '▌   ${plan.primary.labelKo} · 성공 ${pref.successCount}회'
        '${pref.avgSuccessWallSec != null ? ' · 평균 ${pref.avgSuccessWallSec}s' : ''}'
        '${pref.verified ? ' · ✓ 검증됨' : ''}',
      );
    } else {
      lines.add('▌   이번: ${plan.primary.labelKo} (첫 시도 — 성공 시 기억)');
    }
    if (plan.fallbacks.isNotEmpty) {
      lines.add(
        '▌   실패 시 자동: ${plan.fallbacks.take(2).map((c) => c.labelKo).join(' → ')}',
      );
    }
    return lines;
  }

  static Future<String> formatSummaryKo({
    required String projectRoot,
    required String bundleId,
  }) async {
    final BuildRouteProfile? p = await loadProfile(
      projectRoot: projectRoot,
      bundleId: bundleId,
    );
    if (p == null || p.routes.isEmpty) {
      return '▌ (빌드 경로 기억 없음 — 성공 시 자동 학습)';
    }
    final String pref = p.preferredRouteId ?? p.lastRouteId ?? '?';
    final BuildRouteStats? s = p.routes[pref];
    if (s == null) return '▌ 빌드 경로 · 마지막: $pref';
    return '▌ 빌드 경로 · 선호 $pref · 성공 ${s.successCount}회 · '
        '실패 ${s.failureCount}회'
        '${s.verified ? ' · 검증됨' : ''}';
  }

  /// Runs a fallback route inside an existing [job] (no new Terminal window).
  static Future<bool> executeInAppFallback({
    required Job job,
    required BuildRouteCandidate candidate,
    required String projectRoot,
    required String bundleId,
    required String deviceId,
  }) async {
    job.appendLine('');
    job.appendLine('▌ Delete Fix self-heal · 빌드 경로 전환 → ${candidate.labelKo}');
    final Stopwatch sw = Stopwatch()..start();
  try {
    switch (candidate.id) {
      case BuildRouteId.projectSelfHealInstall:
        final ProjectRebuildRoute? route =
            candidate.rebuildRoute ??
                ProjectRebuildScript.findNativeIosDeviceRouteSync(projectRoot);
        if (route == null) return false;
        final List<String> args = route.usesRebuildSh
            ? <String>['scripts/rebuild.sh', route.target]
            : <String>[route.scriptRelativePath];
        final int code = await job.run(
          '/bin/bash',
          args,
          workingDirectory: projectRoot,
          environment: <String, String>{
            'DEVICE_ID': deviceId,
            'DELETEFIX_DEVICE_ID': deviceId,
          },
        );
        sw.stop();
        await recordOutcome(
          projectRoot: projectRoot,
          bundleId: bundleId,
          routeId: candidate.id,
          succeeded: code == 0,
          wallSec: sw.elapsed.inSeconds,
          exitCode: code,
        );
        return code == 0;
      case BuildRouteId.projectInstallScript:
        final String? rel = candidate.installScriptRel ??
            ProjectIosInstallScript.findRelativePathSync(projectRoot);
        if (rel == null) return false;
        final List<String> args = <String>[rel];
        if (deviceId.isNotEmpty) {
          args.add(deviceId);
        }
        final int code = await job.run(
          '/bin/bash',
          args,
          workingDirectory: projectRoot,
          environment: deviceId.isNotEmpty
              ? <String, String>{
                  'DEVICE': deviceId,
                  'DEVICE_ID': deviceId,
                  'DELETEFIX_DEVICE_ID': deviceId,
                }
              : null,
        );
        sw.stop();
        await recordOutcome(
          projectRoot: projectRoot,
          bundleId: bundleId,
          routeId: candidate.id,
          succeeded: code == 0,
          wallSec: sw.elapsed.inSeconds,
          exitCode: code,
        );
        return code == 0;
      case BuildRouteId.deletefixNativeTerminal:
      case BuildRouteId.deletefixFlutterTerminal:
        job.appendLine('▌ 이 경로는 Terminal 전용 — 앱 내 폴백 생략');
        return false;
    }
  } catch (e) {
    job.appendLine('✗ 폴백 실행 오류: $e');
    return false;
  }
  }
}

enum BuildRouteId {
  projectSelfHealInstall,
  projectInstallScript,
  deletefixNativeTerminal,
  deletefixFlutterTerminal,
}

class BuildRouteCandidate {
  const BuildRouteCandidate({
    required this.id,
    required this.labelKo,
    required this.terminalCapable,
    this.rebuildRoute,
    this.installScriptRel,
  });

  final BuildRouteId id;
  final String labelKo;
  final bool terminalCapable;
  final ProjectRebuildRoute? rebuildRoute;
  final String? installScriptRel;
}

class BuildRoutePlan {
  const BuildRoutePlan({
    required this.primary,
    required this.fallbacks,
    this.profile,
  });

  final BuildRouteCandidate primary;
  final List<BuildRouteCandidate> fallbacks;
  final BuildRouteProfile? profile;
}

class BuildRouteProfile {
  BuildRouteProfile({
    required this.projectRoot,
    required this.bundleId,
    Map<String, BuildRouteStats>? routes,
    this.preferredRouteId,
    this.lastRouteId,
    DateTime? updatedAt,
  })  : routes = routes ?? <String, BuildRouteStats>{},
        updatedAt = updatedAt ?? DateTime.now();

  factory BuildRouteProfile.fromJson(Map<String, dynamic> json) {
    final Map<String, BuildRouteStats> routes = <String, BuildRouteStats>{};
    final Object? raw = json['routes'];
    if (raw is Map) {
      for (final MapEntry<dynamic, dynamic> e in raw.entries) {
        if (e.value is Map) {
          routes[e.key.toString()] = BuildRouteStats.fromJson(
            Map<String, dynamic>.from(e.value as Map),
          );
        }
      }
    }
    return BuildRouteProfile(
      projectRoot: json['projectRoot'] as String? ?? '',
      bundleId: json['bundleId'] as String? ?? '',
      routes: routes,
      preferredRouteId: json['preferredRouteId'] as String?,
      lastRouteId: json['lastRouteId'] as String?,
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
    );
  }

  final String projectRoot;
  final String bundleId;
  final Map<String, BuildRouteStats> routes;
  final String? preferredRouteId;
  final String? lastRouteId;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'projectRoot': projectRoot,
        'bundleId': bundleId,
        'routes': routes.map((k, v) => MapEntry(k, v.toJson())),
        'preferredRouteId': preferredRouteId,
        'lastRouteId': lastRouteId,
        'updatedAt': updatedAt.toIso8601String(),
      };
}

class BuildRouteStats {
  BuildRouteStats({
    required this.routeId,
    this.successCount = 0,
    this.failureCount = 0,
    this.lastSuccessAt,
    this.lastFailureAt,
    this.successWallSecSum = 0,
    this.lastWallSec,
    this.lastExitCode,
    this.lastFailureSignature,
    this.verified = false,
  });

  factory BuildRouteStats.fromJson(Map<String, dynamic> json) {
    return BuildRouteStats(
      routeId: json['routeId'] as String? ?? '',
      successCount: (json['successCount'] as num?)?.toInt() ?? 0,
      failureCount: (json['failureCount'] as num?)?.toInt() ?? 0,
      lastSuccessAt:
          DateTime.tryParse(json['lastSuccessAt'] as String? ?? ''),
      lastFailureAt:
          DateTime.tryParse(json['lastFailureAt'] as String? ?? ''),
      successWallSecSum: (json['successWallSecSum'] as num?)?.toInt() ?? 0,
      lastWallSec: (json['lastWallSec'] as num?)?.toInt(),
      lastExitCode: (json['lastExitCode'] as num?)?.toInt(),
      lastFailureSignature: json['lastFailureSignature'] as String?,
      verified: json['verified'] as bool? ?? false,
    );
  }

  final String routeId;
  final int successCount;
  final int failureCount;
  final DateTime? lastSuccessAt;
  final DateTime? lastFailureAt;
  final int successWallSecSum;
  final int? lastWallSec;
  final int? lastExitCode;
  final String? lastFailureSignature;
  final bool verified;

  int? get avgSuccessWallSec =>
      successCount > 0 && successWallSecSum > 0
          ? (successWallSecSum / successCount).round()
          : null;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'routeId': routeId,
        'successCount': successCount,
        'failureCount': failureCount,
        if (lastSuccessAt != null)
          'lastSuccessAt': lastSuccessAt!.toIso8601String(),
        if (lastFailureAt != null)
          'lastFailureAt': lastFailureAt!.toIso8601String(),
        'successWallSecSum': successWallSecSum,
        if (lastWallSec != null) 'lastWallSec': lastWallSec,
        if (lastExitCode != null) 'lastExitCode': lastExitCode,
        if (lastFailureSignature != null)
          'lastFailureSignature': lastFailureSignature,
        'verified': verified,
      };
}

/// Parse route id stored in term_build meta.json.
BuildRouteId? buildRouteIdFromMetaName(String? name) {
  if (name == null || name.isEmpty) return null;
  for (final BuildRouteId id in BuildRouteId.values) {
    if (id.name == name) return id;
  }
  return null;
}
