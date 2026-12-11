import 'dart:io';

import 'flutter_ios_space_safe_build_link.dart';
import 'ios_device_rebuild_history.dart';
import 'ios_native_dep_tier.dart';

/// Auto-detects slow iOS reinstall patterns and skips redundant work.
class IosBuildSpeedOptimizer {
  IosBuildSpeedOptimizer._();

  /// Before purge / rsync / `flutter build`.
  static Future<IosBuildSpeedPlan> plan({
    required String canonicalProjectRoot,
    required String flutterBuildRoot,
    required IosNativeDepTier nativeDepTier,
    void Function(String line)? log,
  }) async {
    final List<String> applied = <String>[];
    bool skipPurge = false;
    bool skipRsync = false;

    final Directory releaseDir =
        Directory('$flutterBuildRoot/build/ios/Release-iphoneos');
    final File runnerApp = File(
      '$flutterBuildRoot/build/ios/iphoneos/Runner.app',
    );
    final bool hasReleaseCache = await releaseDir.exists();
    final bool hasRunnerApp = await runnerApp.exists();

    final int? lastSec = await IosDeviceRebuildHistory.lastSuccessDurationSeconds(
      canonicalProjectRoot,
    );

    if (hasReleaseCache && hasRunnerApp && lastSec != null && lastSec < 600) {
      skipPurge = true;
      applied.add(
        '직전 성공 ${IosDeviceRebuildHistory.formatDurationKo(lastSec)} · '
        '`Release-iphoneos`+`Runner.app` 유지 → purge 건너뜀',
      );
    } else if (hasReleaseCache && hasRunnerApp) {
      applied.add(
        '`Release-iphoneos` 캐시 있음 → 증분 purge만 (Runner.app+XCBuildData)',
      );
    } else if (!hasReleaseCache) {
      applied.add(
        '첫 기기 빌드 또는 `Release-iphoneos` 없음 → 네이티브 Pod 컴파일이 길 수 있음 '
        '(대략 ${IosNativeDepTierUtil.cleanBuildEtaBandKo(nativeDepTier)})',
      );
    }

    if (FlutterIosSpaceSafeBuildLink.projectPathNeedsSpaceSafeIosBuild(
      canonicalProjectRoot,
    )) {
      final bool mirrorFresh =
          await FlutterIosSpaceSafeBuildLink.mirrorLooksFresh(
        canonicalProjectRoot,
      );
      if (mirrorFresh) {
        skipRsync = true;
        applied.add('경로 미러 최신 → rsync 건너뜀 (수십 초 절약)');
      } else {
        applied.add(
          '경로에 공백·쉼표 → 미러 동기화 필요 (한 번만, 이후 재사용)',
        );
      }
    }

    final String summary = applied.isEmpty
        ? '표준 증분 빌드'
        : applied.join(' · ');

    log?.call('▌ ─── iOS 속도 자동 분석 ───');
    log?.call(IosNativeDepTierUtil.autoDetectLogLineKo(nativeDepTier));
    for (final String a in applied) {
      log?.call('▌ · $a');
    }
    if (lastSec != null && lastSec > 0) {
      log?.call(
        '▌ 목표: 직전과 비슷하게 **${IosDeviceRebuildHistory.formatDurationKo(lastSec)}** '
        '(빌드+설치 합산)',
      );
    }

    return IosBuildSpeedPlan(
      skipArtifactPurge: skipPurge,
      skipRsyncMirror: skipRsync,
      summaryKo: summary,
      appliedOptimizations: applied,
    );
  }
}

class IosBuildSpeedPlan {
  const IosBuildSpeedPlan({
    required this.skipArtifactPurge,
    required this.skipRsyncMirror,
    required this.summaryKo,
    required this.appliedOptimizations,
  });

  final bool skipArtifactPurge;
  final bool skipRsyncMirror;
  final String summaryKo;
  final List<String> appliedOptimizations;
}
