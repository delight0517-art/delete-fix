import 'dart:io';

import 'failure_patterns.dart';
import 'ios_runner_bundle_patch.dart';
import 'mac_disk_space_recovery.dart';

/// Result of scanning/restoring `project.pbxproj` after a crashed sibling install.
enum IosRunnerBundleRecoveryOutcome {
  unchanged,
  restoredFromBackup,
  strippedStaleSuffix,
}

/// Ensures Runner `PRODUCT_BUNDLE_IDENTIFIER` matches [expectedBaseBundleId] when
/// a previous Delete Fix sibling install was interrupted (`.deletefixbak` or
/// leftover `base.suffix` in the file).
Future<IosRunnerBundleRecoveryOutcome> ensureFlutterIosRunnerBundleIdClean({
  required String projectRoot,
  required String expectedBaseBundleId,
  void Function(String line)? log,
}) async {
  final File pbx = File('$projectRoot/ios/Runner.xcodeproj/project.pbxproj');
  if (!await pbx.exists()) return IosRunnerBundleRecoveryOutcome.unchanged;

  final File backup = File('${pbx.path}.deletefixbak');
  if (await backup.exists()) {
    try {
      await backup.copy(pbx.path);
      await backup.delete();
      log?.call(
        '▌ ✓ 이전 작업이 끊겨 남은 `project.pbxproj.deletefixbak` 을 복구했습니다.',
      );
      return IosRunnerBundleRecoveryOutcome.restoredFromBackup;
    } catch (e) {
      log?.call('▌ ⚠ pbxproj 백업 복구 실패: $e');
      if (failureLogLooksLikeDiskFull(e.toString())) {
        log?.call(
          '▌ → **Mac 디스크 부족**으로 pbxproj 백업·복사가 실패한 것으로 보입니다. '
          '개발 캐시 정리를 시도합니다…',
        );
        await MacDiskSpaceRecovery.runDeveloperCacheCleanup(
          log: log ?? (_) {},
          projectBuildRoot: projectRoot,
        );
      }
    }
  }

  final String base = expectedBaseBundleId.trim();
  if (base.isEmpty) return IosRunnerBundleRecoveryOutcome.unchanged;

  final String? current = await readFlutterIosRunnerBundleId(projectRoot);
  if (current == null || current == base) {
    return IosRunnerBundleRecoveryOutcome.unchanged;
  }

  final String? strippedBase = _stripAnyDeleteFixSiblingSuffix(current, base);
  if (strippedBase != null && strippedBase != current) {
    final bool ok = await applyExactRunnerBundleIdPatch(
      pbxprojFile: pbx,
      oldId: current,
      newId: strippedBase,
    );
    if (ok) {
      log?.call(
        '▌ ✓ 남아 있던 번들 ID `$current` → `$strippedBase` 로 자동 복구했습니다. '
        '(이전 별도 앱 설치가 중간에 끊긴 경우)',
      );
      return IosRunnerBundleRecoveryOutcome.strippedStaleSuffix;
    }
  }

  if (current.startsWith('$base.')) {
    final bool ok = await applyExactRunnerBundleIdPatch(
      pbxprojFile: pbx,
      oldId: current,
      newId: base,
    );
    if (ok) {
      log?.call(
        '▌ ✓ 남아 있던 번들 ID `$current` → `$base` 로 자동 복구했습니다.',
      );
      return IosRunnerBundleRecoveryOutcome.strippedStaleSuffix;
    }
  }
  return IosRunnerBundleRecoveryOutcome.unchanged;
}

/// If [current] ends with `.<suffix>` where suffix is a valid Delete Fix
/// sibling segment, returns the base portion; otherwise null.
String? _stripAnyDeleteFixSiblingSuffix(String current, String expectedBase) {
  final int dot = current.lastIndexOf('.');
  if (dot <= 0) return null;
  final String suffix = current.substring(dot + 1);
  if (!isValidSiblingBundleSuffix(suffix)) return null;
  final String inferredBase = current.substring(0, dot);
  if (expectedBase.isNotEmpty &&
      inferredBase != expectedBase &&
      !expectedBase.startsWith('$inferredBase.')) {
    return null;
  }
  return inferredBase;
}
