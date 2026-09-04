import 'dart:convert';
import 'dart:io';

import 'flutter_ios_space_safe_build_link.dart';
import 'ios_project_path_risk.dart';
import 'memory_safe_mode.dart';
import 'silent_log.dart';

/// Per-project crash memory + automatic mitigations so the same folder
/// (e.g. `library,content,sns/…/isle`) does not repeatedly kill Delete Fix.
class IosRebuildCrashImmunity {
  IosRebuildCrashImmunity._();

  static const String _prefsFileName = 'ios_rebuild_crash_immunity.json';
  static const Duration _window = Duration(minutes: 30);
  static const int _warnAfter = 2;
  static const int _heavyAfter = 3;

  static Future<Directory> _storeDir() async {
    final String home = Platform.environment['HOME'] ?? '';
    final Directory d = Directory(
      '$home/Library/Application Support/dev.rogan.deletefix',
    );
    if (!await d.exists()) {
      await d.create(recursive: true);
    }
    return d;
  }

  static Future<File> _prefsFile() async {
    final Directory d = await _storeDir();
    return File('${d.path}/$_prefsFileName');
  }

  static String _key(String projectRoot) {
    try {
      return Directory(projectRoot.trim()).resolveSymbolicLinksSync();
    } catch (_) {
      return projectRoot.trim();
    }
  }

  static Future<Map<String, dynamic>> _readAll() async {
    try {
      final File f = await _prefsFile();
      if (!await f.exists()) return <String, dynamic>{};
      final Object? decoded = jsonDecode(await f.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return <String, dynamic>{};
  }

  static Future<void> _writeAll(Map<String, dynamic> all) async {
    try {
      await (await _prefsFile()).writeAsString(
        const JsonEncoder.withIndent('  ').convert(all),
      );
    } catch (_) {}
  }

  /// Call on boot when [CrashSessionTracker] detects unclean exit during rebuild.
  static Future<void> recordUncleanExit({
    required String? projectPath,
    String? phase,
  }) async {
    if (projectPath == null || projectPath.trim().isEmpty) return;
    if (phase != 'ios_rebuild' && phase != 'ios_build') return;
    final String key = _key(projectPath);
    final Map<String, dynamic> all = await _readAll();
    final Map<String, dynamic> row =
        Map<String, dynamic>.from((all[key] as Map<String, dynamic>?) ?? {});
    final int count = ((row['uncleanCount'] as num?)?.toInt() ?? 0) + 1;
    row['uncleanCount'] = count;
    row['lastUncleanAt'] = DateTime.now().toIso8601String();
    row['lastPhase'] = phase;
    // Always recompute — if the folder was renamed (comma removed) the stored
    // value from before the rename would still say true otherwise.
    final bool hasComma = IosProjectPathRisk.hasComma(key);
    row['commaPath'] = hasComma;
    all[key] = row;
    await _writeAll(all);
    await SilentLog.info(
      'ios_rebuild_crash_immunity',
      'record_unclean key=${key.split('/').last} count=$count comma=$hasComma',
    );
  }

  /// Before [InstallerPipeline.rebuildAndInstall] — log, auto-mitigate, optionally block.
  static Future<IosRebuildImmunityPlan> planPreflight(String projectRoot) async {
    final String key = _key(projectRoot);
    final Map<String, dynamic> all = await _readAll();
    final Map<String, dynamic> row =
        Map<String, dynamic>.from((all[key] as Map<String, dynamic>?) ?? {});
    final DateTime now = DateTime.now();
    final int recent = _recentUncleanCount(row, now);
    final bool comma = IosProjectPathRisk.hasComma(key);
    final bool mirror = IosProjectPathRisk.needsSpaceSafeMirror(key);
    final bool mitigated = row['mitigationAppliedAt'] != null;

    final List<String> logLines = <String>[];
    logLines.add(
      '▌ ─── 프로젝트 크래시 면역 분석 (${key.split(Platform.pathSeparator).last}) ───',
    );
    logLines.add(IosProjectPathRisk.describeKo(key));
    if (recent > 0) {
      logLines.add(
        '▌ 최근 ${_window.inMinutes}분 안 비정상 종료 **$recent회** (이 폴더에서 Delete Fix가 '
        '빌드 도중 꺼짐).',
      );
    }

    bool quietCoreDevice = false;
    bool forceMemorySafe = false;
    bool forceMirror = false;
    String? blockReasonKo;

    if (comma) {
      logLines.add(
        '▌ **Isle 같은 쉼표 경로**는 Flutter/Xcode가 원본 경로로 빌드하면 '
        '`Improperly formatted define flag` 또는 **갑작스런 앱 종료**가 날 수 있어요. '
        'Delete Fix는 **미러에서만** 빌드합니다 (소스는 건드리지 않음).',
      );
      forceMirror = true;
      quietCoreDevice = true;
      logLines.add(
        '▌ 쉼표 경로: 기기 목록·연결 표시 **자동 일시 중단** — '
        '재설치 중 devicectl 이 겹치면 CoreDevice가 끊깁니다.',
      );
    }

    if (recent >= _heavyAfter) {
      quietCoreDevice = true;
      forceMemorySafe = true;
      logLines.add(
        '▌ 자동 면역: CoreDevice 목록·진단 **일시 중단** + 메모리 절약 모드 — '
        '다른 재설치와 겹치면 Mac이 Delete Fix를 또 끌 수 있어요.',
      );
    } else if (recent >= _warnAfter) {
      forceMemorySafe = true;
      logLines.add(
        '▌ 자동 면역: 메모리 절약 모드 켜기 — Xcode·미러 rsync와 RAM 경쟁을 줄입니다.',
      );
    }

    // Two-tier block: first offer mitigations; if those have been applied and
    // we're STILL crashing, force a cool-down regardless (count ≥ heavyAfter).
    if (recent >= 5 && !mitigated) {
      blockReasonKo =
          '이 프로젝트에서 Delete Fix가 너무 자주 강제 종료됐어요. '
          '다른 재설치를 모두 취소하고, 아래 「자동 완화 적용」 후 2~3분 뒤 다시 시도하세요.';
    } else if (recent >= _heavyAfter && mitigated) {
      // Mitigations were applied but the crash keeps happening — something
      // bigger is wrong (memory genuinely too low, Xcode state corrupt, etc.).
      // Force a 2-minute cool-down so the system can flush swap.
      blockReasonKo =
          '자동 완화를 적용했는데도 이 프로젝트에서 **$recent회 연속** 강제 종료됐어요. '
          '다른 앱을 모두 닫고 2분 뒤 다시 시도하거나, '
          '「실패·오류 기록」에서 상세 원인을 확인하세요.';
    }

    return IosRebuildImmunityPlan(
      projectKey: key,
      recentUncleanCount: recent,
      commaPath: comma,
      needsMirror: mirror,
      quietCoreDevice: quietCoreDevice,
      forceMemorySafe: forceMemorySafe,
      forceMirror: forceMirror,
      blockStart: blockReasonKo != null,
      blockReasonKo: blockReasonKo,
      logLines: logLines,
    );
  }

  static int _recentUncleanCount(Map<String, dynamic> row, DateTime now) {
    final String? at = row['lastUncleanAt'] as String?;
    if (at == null) return 0;
    final DateTime? last = DateTime.tryParse(at);
    if (last == null) return 0;
    if (now.difference(last) > _window) return 0;
    return (row['uncleanCount'] as num?)?.toInt() ?? 0;
  }

  /// User / crash sheet: persist mitigations + reset streak after user acknowledges.
  static Future<void> applyAutomaticMitigations(String projectRoot) async {
    final String key = _key(projectRoot);
    await MemorySafeModeController.instance.setUserPreferred(true);
    final Map<String, dynamic> all = await _readAll();
    final Map<String, dynamic> row =
        Map<String, dynamic>.from((all[key] as Map<String, dynamic>?) ?? {});
    row['mitigationAppliedAt'] = DateTime.now().toIso8601String();
    row['uncleanCount'] = 0;
    all[key] = row;
    await _writeAll(all);
    await SilentLog.info(
      'ios_rebuild_crash_immunity',
      'mitigations_applied key=${key.split('/').last}',
    );
  }

  /// Apply plan side effects at rebuild start (memory safe, mirror hint).
  static Future<void> applyPlanEffects(IosRebuildImmunityPlan plan) async {
    if (plan.forceMemorySafe) {
      await MemorySafeModeController.instance.setUserPreferred(true);
    }
    if (plan.forceMirror &&
        FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
          plan.projectKey,
        )) {
      // Mirror session runs in rebuild body; flag ensures skipRsyncIfFresh only when safe.
      await SilentLog.info(
        'ios_rebuild_crash_immunity',
        'force_mirror_build_root',
      );
    }
  }
}

class IosRebuildImmunityPlan {
  const IosRebuildImmunityPlan({
    required this.projectKey,
    required this.recentUncleanCount,
    required this.commaPath,
    required this.needsMirror,
    required this.quietCoreDevice,
    required this.forceMemorySafe,
    required this.forceMirror,
    required this.blockStart,
    required this.blockReasonKo,
    required this.logLines,
  });

  final String projectKey;
  final int recentUncleanCount;
  final bool commaPath;
  final bool needsMirror;
  final bool quietCoreDevice;
  final bool forceMemorySafe;
  final bool forceMirror;
  final bool blockStart;
  final String? blockReasonKo;
  final List<String> logLines;

  void logTo(void Function(String line) append) {
    for (final String l in logLines) {
      append(l);
    }
  }
}
