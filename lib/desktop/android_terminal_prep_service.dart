import 'dart:io';

import 'android_compile_sdk_align_patch.dart';
import 'android_jvm_align_patch.dart';

/// Runs Android Gradle fixes **inside Delete Fix** before any Terminal recipe
/// (clipboard, job script, external Terminal) is generated.
abstract final class AndroidTerminalPrepService {
  AndroidTerminalPrepService._();

  /// JVM align + `evaluationDependsOn` / `afterEvaluate` repair.
  static Future<AndroidTerminalPrepResult> prepare({
    required String projectRoot,
    void Function(String line)? onStatus,
  }) async {
    final String root = projectRoot.trim();
    final void Function(String line) log = onStatus ?? (_) {};

    if (!await Directory('$root/android').exists()) {
      return const AndroidTerminalPrepResult(skipped: true);
    }

    var repaired = false;
    var patched = false;

    if (await AndroidJvmAlignPatch.needsAfterEvaluateRepair(root)) {
      log(
        '▌ Gradle: evaluationDependsOn + afterEvaluate 충돌 감지 — '
        'build.gradle.kts 자동 수정 중…',
      );
      repaired = await AndroidJvmAlignPatch.repairAfterEvaluateConflictIfNeeded(
        projectRoot: root,
        log: log,
      );
    }
    if (!repaired &&
        await AndroidJvmAlignPatch.needsCompileOptionsFinalizedRepair(root)) {
      log(
        '▌ Gradle: sourceCompatibility finalized 위험 — '
        'JVM 블록을 task-only 로 교체합니다…',
      );
      repaired = await AndroidJvmAlignPatch.repairCompileOptionsFinalizedIfNeeded(
        projectRoot: root,
        log: log,
      );
    }

    if (!repaired) {
      patched = await AndroidJvmAlignPatch.upgradeWeakKtsBlockIfNeeded(
        projectRoot: root,
        log: log,
      );
    }
    if (!repaired && !patched) {
      patched = await AndroidJvmAlignPatch.applyIfNeeded(
        projectRoot: root,
        log: log,
      );
    }

    // Independent of JVM alignment: lift plugin compileSdk so AGP can link
    // AppCompat themes (flutter_inappwebview verifyReleaseResources).
    var compileSdkPatched = false;
    if (await AndroidCompileSdkAlignPatch.needsAfterEvaluateRepair(root)) {
      log(
        '▌ Gradle: compileSdk floor + evaluationDependsOn 충돌 — '
        'plugins.withId 로 교체합니다…',
      );
      compileSdkPatched =
          await AndroidCompileSdkAlignPatch.repairAfterEvaluateConflictIfNeeded(
        projectRoot: root,
        log: log,
      );
    }
    if (!compileSdkPatched) {
      compileSdkPatched =
          await AndroidCompileSdkAlignPatch.repairBrokenKtsBlockIfNeeded(
        projectRoot: root,
        log: log,
      );
    }
    if (await AndroidCompileSdkAlignPatch.needsAlignment(root)) {
      log(
        '▌ Gradle: 플러그인 compileSdk floor 누락 — '
        'AppCompat 리소스 링크 오류 방지 블록을 추가합니다…',
      );
      compileSdkPatched = await AndroidCompileSdkAlignPatch.applyIfNeeded(
        projectRoot: root,
        log: log,
      );
    }

    if (repaired || patched || compileSdkPatched) {
      log('▌ ✓ Android Gradle 사전 준비 완료 — Terminal 명령을 생성합니다.');
    }

    return AndroidTerminalPrepResult(
      repairedAfterEvaluate: repaired,
      jvmPatchApplied: patched,
      compileSdkFloorApplied: compileSdkPatched,
    );
  }
}

class AndroidTerminalPrepResult {
  const AndroidTerminalPrepResult({
    this.skipped = false,
    this.repairedAfterEvaluate = false,
    this.jvmPatchApplied = false,
    this.compileSdkFloorApplied = false,
  });

  final bool skipped;
  final bool repairedAfterEvaluate;
  final bool jvmPatchApplied;
  final bool compileSdkFloorApplied;

  bool get changed =>
      repairedAfterEvaluate || jvmPatchApplied || compileSdkFloorApplied;
}
