import 'dart:io';

import 'ios_manual_terminal_recipe.dart';
import 'ios_project_path_risk.dart';
import 'ios_project_staleness_guard.dart';
import 'ios_terminal_build_orchestrator.dart';
import 'ios_terminal_recipe_guard.dart';
/// **Single hub** for every Flutter iPhone Terminal path in Delete Fix:
/// clipboard copy, Terminal.app launch, job actions, route sheet, inspector.
///
/// When the project path has spaces or commas, this service runs the same
/// **rsync mirror + xcconfig lock** as in-app reinstall *before* any recipe
/// text leaves the app, then validates the script does not embed the unsafe
/// canonical path in executable lines.
abstract final class IosTerminalRecipeService {
  IosTerminalRecipeService._();

  /// Builds a copy-paste / Terminal script for Flutter or native iOS.
  static Future<IosTerminalRecipeResult> build({
    required String projectRoot,
    required String coreDeviceUuid,
    required String bundleIdentifier,
    String? deviceNameHint,
    String? productNameHint,
    String? siblingSuffixNote,
    void Function(String line)? onStatus,
  }) async {
    final String root = projectRoot.trim();
    final void Function(String line) status = onStatus ?? (_) {};

    if (!await File('$root/pubspec.yaml').exists()) {
      final String recipe = await IosManualTerminalRecipe.build(
        projectRoot: root,
        coreDeviceUuid: coreDeviceUuid,
        bundleIdentifier: bundleIdentifier,
        deviceNameHint: deviceNameHint,
        productNameHint: productNameHint,
        siblingSuffixNote: siblingSuffixNote,
      );
      return IosTerminalRecipeResult(
        recipe: recipe,
        canonicalRoot: root,
        buildRoot: root,
        usedMirror: false,
      );
    }

    // 방치된 옛 복제 폴더(같은 번들 ID를 가진 스캔 후보 중 하나) 를 잘못
    // 골랐을 때 조기에 잡아낸다 — 안 그러면 미러 복사·pod install·Xcode
    // 빌드를 전부 거친 뒤(수십~백여 초) "unable to find directory entry"
    // 같은 알아보기 힘든 에러로 실패한다(2026-07-20 실사용 사고).
    final String? staleWarning =
        await IosProjectStalenessGuard.checkMissingAssets(root);
    if (staleWarning != null) {
      throw StateError(staleWarning);
    }

    final bool needsMirror = IosProjectPathRisk.needsSpaceSafeMirror(root);
    IosTerminalBuildBundle? prepared;

    if (needsMirror) {
      status(
        '▌ 경로에 공백·쉼표 — 미러 복사·xcconfig 고정 준비 중… (수십 초)',
      );
      status(IosProjectPathRisk.describeKo(root));
      prepared = await IosTerminalBuildOrchestrator.prepare(
        projectRoot: root,
        coreDeviceUuid: coreDeviceUuid,
        bundleIdentifier: bundleIdentifier,
        deviceNameHint: deviceNameHint,
        lightweightDartPrep: false,
        log: status,
      );
      status(
        prepared.usedMirror
            ? '▌ ✓ 미러 준비 완료 — 터미널 명령은 안전한 경로만 사용합니다.'
            : '▌ ✓ 경로 준비 완료',
      );
    }

    final String recipe = await IosManualTerminalRecipe.build(
      projectRoot: root,
      coreDeviceUuid: coreDeviceUuid,
      bundleIdentifier: bundleIdentifier,
      deviceNameHint: deviceNameHint,
      productNameHint: productNameHint,
      siblingSuffixNote: siblingSuffixNote,
      preparedFlutterBundle: prepared,
    );

    final String buildRoot = prepared?.buildRoot ?? root;
    final bool usedMirror = prepared?.usedMirror ?? false;

    IosTerminalRecipeGuard.assertExecutableLinesUseSafeRoot(
      recipe: recipe,
      canonicalRoot: prepared?.canonicalRoot ?? root,
      safeBuildRoot: buildRoot,
      usedMirror: usedMirror || !needsMirror,
    );

    return IosTerminalRecipeResult(
      recipe: recipe,
      canonicalRoot: prepared?.canonicalRoot ?? root,
      buildRoot: buildRoot,
      usedMirror: usedMirror,
    );
  }
}

class IosTerminalRecipeResult {
  const IosTerminalRecipeResult({
    required this.recipe,
    required this.canonicalRoot,
    required this.buildRoot,
    required this.usedMirror,
  });

  final String recipe;
  final String canonicalRoot;
  final String buildRoot;
  final bool usedMirror;

  String clipboardStatusKo({required bool copiedToClipboard}) {
    if (!usedMirror) {
      return copiedToClipboard
          ? '터미널용 명령을 클립보드에 복사했어요.'
          : '터미널 스크립트를 준비했어요.';
    }
    return copiedToClipboard
        ? '▌ 경로 미러 반영 — 쉼표·공백 없는 빌드 경로로 '
            '클립보드에 복사했어요. (원본 폴더는 그대로)'
        : '▌ 경로 미러 반영 — Terminal 스크립트가 안전한 경로를 사용합니다.';
  }
}
