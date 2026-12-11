import 'dart:io';

import 'build_solution_memory.dart';
import 'failure_patterns.dart';
import 'ios_runner_bundle_patch.dart';
import 'ios_swift_sdk_mismatch_patch.dart';
import 'ios_xcode_signing_autofix.dart';
import 'failure_patterns.dart';
import 'jobs.dart';

/// Rule-based “autopilot” (no API key): detect failure class → apply fix →
/// remember what worked for next time.
class IosBuildAutopilot {
  IosBuildAutopilot._();

  /// After a failed `flutter build ios`, try known fixes. Returns true if the
  /// caller should **retry the build** immediately.
  static Future<bool> tryRecoverBuildFailure({
    required Job job,
    required String projectRoot,
    required String logJoined,
    String? siblingSuffix,
    void Function(String line)? log,
  }) async {
    final void Function(String line) out = log ?? job.appendLine;

    if (failureLogLooksLikeXcodeDevelopmentTeamMissing(logJoined) ||
        failureLogLooksLikeTerminalNativeYourAppPlaceholder(logJoined)) {
      out(
        '▌ 자동 파일럿: Xcode **Development Team** · 번들 ID · '
        'Terminal `.app` 경로를 점검·수정합니다…',
      );
      final IosXcodeSigningEnsureResult ensure =
          await IosXcodeSigningAutofix.ensure(
        projectRoot: projectRoot,
        productNameHint: projectRoot.split('/').last,
        log: out,
      );
      if (ensure.ready) {
        out('▌ ✓ pbxproj 서명 자동 수정 완료 — 같은 작업을 **다시 시도**하세요.');
        return true;
      }
      out(
        '▌ ✗ Team ID 를 찾지 못했어요. Xcode → Settings → Accounts 후 '
        'Signing & Capabilities 에서 Team 을 선택하세요.',
      );
      return false;
    }

    if (failureLogLooksLikeEmbeddedBinaryBundlePrefix(logJoined)) {
      final String? remembered = await BuildSolutionMemory.preferredSolution(
        BuildSolutionMemory.patternEmbeddedBinaryFamily,
      );
      final int hits = await BuildSolutionMemory.successCount(
        BuildSolutionMemory.patternEmbeddedBinaryFamily,
      );
      if (hits > 0) {
        out(
          '▌ 자동 파일럿: **이전에 성공한 복구** ($hits회) — '
          '확장 타깃 번들 ID 동기화 (`$remembered`)',
        );
      } else {
        out(
          '▌ 자동 파일럿: Xcode 「Embedded binary bundle identifier」 '
          '→ 앱 확장 번들 ID를 부모와 같이 패치합니다.',
        );
      }
      if (siblingSuffix == null || siblingSuffix.isEmpty) {
        out(
          '▌ 별도 앱 접미사 없이 이 오류가 나면 Xcode에서 확장 타깃 '
          'PRODUCT_BUNDLE_IDENTIFIER 를 수동 확인하세요.',
        );
        return false;
      }
      final File pbx = File(
        '$projectRoot/ios/Runner.xcodeproj/project.pbxproj',
      );
      final String? current = await readFlutterIosRunnerBundleId(projectRoot);
      if (current == null) return false;
      final SiblingBundleIdPatchPlan plan = planSiblingBundleIdPatch(
        currentInPbx: current,
        suffixSegment: siblingSuffix,
      );
      final String familyBase =
          siblingPatchFamilyBase(current, siblingSuffix);
      final FamilyBundleIdPatchResult family =
          await applyFamilySiblingBundleIdPatch(
        pbxprojFile: pbx,
        baseBundleId: familyBase,
        newBaseBundleId: plan.buildBundleId,
      );
      if (!family.changed) {
        out('▌ 자동 파일럿: 패밀리 패치할 항목이 없었어요 (이미 동기화됐을 수 있음).');
        return false;
      }
      for (final String line in family.patchedIds.take(5)) {
        out('▌   · $line');
      }
      await BuildSolutionMemory.recordSuccess(
        patternId: BuildSolutionMemory.patternEmbeddedBinaryFamily,
        solutionId: BuildSolutionMemory.solutionFamilyBundlePatch,
        noteKo: 'Share/VPN 확장 포함 sibling 번들 ID',
      );
      return true;
    }

    if (failureLogLooksLikeStuckDeviceInstallAfterBuild(logJoined)) {
      final int hits = await BuildSolutionMemory.successCount(
        BuildSolutionMemory.patternInstallStuck,
      );
      if (hits > 0) {
        out(
          '▌ 자동 파일럿: 이전 성공($hits회) — 폰 설치 멈춤은 USB·동시 재설치 '
          '취소 후 재시도하세요.',
        );
      }
      return false;
    }

    if (IosSwiftSdkMismatchPatch.isEligible(logJoined)) {
      final int hits = await BuildSolutionMemory.successCount(
        BuildSolutionMemory.patternIosSwiftSdkMismatch,
      );
      out(
        hits > 0
            ? '▌ 자동 파일럿: **iOS Swift SDK API 불일치** ($hits회 성공 기억) — '
                'Runner Swift 소스를 패치합니다.'
            : '▌ 자동 파일럿: **Xcode Swift 컴파일** 실패 — '
                'CMTime / AVAudio API를 iOS SDK에 맞게 고칩니다.',
      );
      out(
        '▌ Flutter·pod install 은 통과했을 수 있어요. '
        '네이티브 빌드만 막히면 폰 버전이 **안 올라갑니다**.',
      );
      final bool patched = await IosSwiftSdkMismatchPatch.attemptRecovery(
        projectRoot: projectRoot,
        logText: logJoined,
        log: out,
      );
      if (patched) {
        await BuildSolutionMemory.recordSuccess(
          patternId: BuildSolutionMemory.patternIosSwiftSdkMismatch,
          solutionId: BuildSolutionMemory.solutionSwiftSdkSourcePatch,
          noteKo: 'CMTime·AVAudio Swift 패치',
        );
        return true;
      }
    }

    return false;
  }

  /// Call when a full reinstall succeeds so autopilot can reinforce memory.
  static Future<void> onRebuildSuccess({
    required String logJoined,
    String? siblingSuffix,
  }) async {
    if (siblingSuffix != null &&
        siblingSuffix.isNotEmpty &&
        logJoined.contains('번들 ID 패밀리 패치')) {
      await BuildSolutionMemory.recordSuccess(
        patternId: BuildSolutionMemory.patternEmbeddedBinaryFamily,
        solutionId: BuildSolutionMemory.solutionFamilyBundlePatch,
      );
    }
  }
}
