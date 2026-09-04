import 'dart:io';

import 'android_compile_sdk_align_patch.dart';
import 'android_jvm_align_patch.dart';
import 'apple_signing_requirements.dart';
import 'deploy_platform_targets.dart';
import 'models.dart';
import 'native_apple_build.dart';
import 'project_store.dart';

/// Category of build-health issue detected before/after Terminal builds.
enum ProjectBuildHealthKind {
  androidJvmMisaligned,
  androidJvmWeakKts,
  androidCompileSdkFloor,
  iosNetworkExtensionSigning,
  iosNativeNeedsPhone,
  flutterAndroidReady,
}

/// One finding for a project (fixed or needs manual action).
class ProjectBuildHealthFinding {
  const ProjectBuildHealthFinding({
    required this.projectRoot,
    required this.projectLabel,
    required this.kind,
    required this.koTitle,
    required this.koDetail,
    required this.autoFixable,
    this.fixed = false,
    this.fixSkippedReason,
  });

  final String projectRoot;
  final String projectLabel;
  final ProjectBuildHealthKind kind;
  final String koTitle;
  final String koDetail;
  final bool autoFixable;
  final bool fixed;
  final String? fixSkippedReason;
}

/// Aggregated scan across [ProjectStore] projects.
class ProjectBuildHealthReport {
  const ProjectBuildHealthReport({
    required this.findings,
    required this.projectsScanned,
    required this.fixedCount,
    required this.needsManualCount,
  });

  final List<ProjectBuildHealthFinding> findings;
  final int projectsScanned;
  final int fixedCount;
  final int needsManualCount;

  bool get hasIssues => findings.isNotEmpty;
}

/// Scans and applies **safe** Gradle/JVM patches across user projects.
///
/// Manual-only items (VPN Team signing, Developer Program) are reported but
/// not mutated.
abstract final class ProjectBuildHealth {
  ProjectBuildHealth._();

  /// Runs checks + optional fixes for one project (Terminal preflight).
  static Future<ProjectBuildHealthReport> runForProject({
    required FlutterProject project,
    required void Function(String line) log,
    bool applyFixes = true,
  }) async {
    final List<ProjectBuildHealthFinding> findings = <ProjectBuildHealthFinding>[];
    await _inspectProject(
      project: project,
      log: log,
      applyFixes: applyFixes,
      out: findings,
    );
    return _summarize(findings, projectsScanned: 1);
  }

  /// Scans all known projects (Mac / iPhone / Android tabs share [ProjectStore]).
  static Future<ProjectBuildHealthReport> scanAll({
    void Function(String line)? log,
    bool applyFixes = true,
    List<FlutterProject>? projects,
  }) async {
    final List<FlutterProject> list =
        projects ?? ProjectStore.instance.projects;
    final List<ProjectBuildHealthFinding> findings = <ProjectBuildHealthFinding>[];
    final void Function(String line) put = log ?? ((_) {});

    put('▌ ─── 프로젝트 빌드 점검 (${list.length}개) ───');
    for (final FlutterProject p in list) {
      await _inspectProject(
        project: p,
        log: put,
        applyFixes: applyFixes,
        out: findings,
      );
    }
    final ProjectBuildHealthReport report =
        _summarize(findings, projectsScanned: list.length);
    put(
      '▌ 완료: ${report.findings.length}건 이슈 · '
      '자동 수리 ${report.fixedCount} · '
      '수동 필요 ${report.needsManualCount}',
    );
    return report;
  }

  static ProjectBuildHealthReport _summarize(
    List<ProjectBuildHealthFinding> findings, {
    required int projectsScanned,
  }) {
    final int fixed =
        findings.where((ProjectBuildHealthFinding f) => f.fixed).length;
    final int manual = findings
        .where((ProjectBuildHealthFinding f) => !f.fixed && f.autoFixable == false)
        .length;
    return ProjectBuildHealthReport(
      findings: findings,
      projectsScanned: projectsScanned,
      fixedCount: fixed,
      needsManualCount: manual,
    );
  }

  static Future<void> _inspectProject({
    required FlutterProject project,
    required void Function(String line) log,
    required bool applyFixes,
    required List<ProjectBuildHealthFinding> out,
  }) async {
    final String root = project.rootPath;
    final String label = project.folderName;

    if (await DeployPlatformTargets.hasAndroid(project)) {
      await _checkAndroid(
        root: root,
        label: label,
        log: log,
        applyFixes: applyFixes,
        out: out,
      );
    }

    if (isNativeAppleBuildableKind(project.kind) ||
        await DeployPlatformTargets.hasIos(project)) {
      await _checkNativeApple(
        project: project,
        log: log,
        out: out,
      );
    }
  }

  static Future<void> _checkAndroid({
    required String root,
    required String label,
    required void Function(String line) log,
    required bool applyFixes,
    required List<ProjectBuildHealthFinding> out,
  }) async {
    // compileSdk floor — runs independently of JVM alignment (a project can be
    // JVM-aligned yet still hit the AppCompat resource-linking failure).
    if (await AndroidCompileSdkAlignPatch.needsAlignment(root)) {
      var sdkFixed = false;
      String? sdkSkip;
      if (applyFixes) {
        sdkFixed = await AndroidCompileSdkAlignPatch.repairBrokenKtsBlockIfNeeded(
          projectRoot: root,
          log: log,
        );
        sdkFixed = await AndroidCompileSdkAlignPatch.applyIfNeeded(
              projectRoot: root,
              log: log,
            ) ||
            sdkFixed;
        if (!sdkFixed) sdkSkip = '이미 패치됨 또는 android/ 없음';
      }
      out.add(
        ProjectBuildHealthFinding(
          projectRoot: root,
          projectLabel: label,
          kind: ProjectBuildHealthKind.androidCompileSdkFloor,
          koTitle: 'Android compileSdk floor (AppCompat 리소스 링크)',
          koDetail:
              'flutter_inappwebview 등 플러그인이 낮은 compileSdk로 빌드돼 '
              'verifyReleaseResources에서 Base.V*.Theme.AppCompat 링크가 깨질 수 있어요.',
          autoFixable: true,
          fixed: sdkFixed,
          fixSkippedReason: sdkSkip,
        ),
      );
      if (sdkFixed) {
        log('▌ ✓ $label — Android compileSdk floor 적용');
      }
    }

    final bool needs = await AndroidJvmAlignPatch.needsAlignment(root);
    if (!needs) return;

    final File kts = File('$root/android/build.gradle.kts');
    String? ktsText;
    if (await kts.exists()) {
      ktsText = await kts.readAsString();
    }
    final bool weakKts = ktsText != null &&
        ktsText.contains('KotlinCompile') &&
        !RegExp(
          r'afterEvaluate\s*\{[\s\S]*KotlinCompile',
          multiLine: true,
        ).hasMatch(ktsText);

    final ProjectBuildHealthKind kind = weakKts
        ? ProjectBuildHealthKind.androidJvmWeakKts
        : ProjectBuildHealthKind.androidJvmMisaligned;

    var fixed = false;
    String? skip;
    if (applyFixes) {
      if (await AndroidJvmAlignPatch.needsAfterEvaluateRepair(root)) {
        fixed = await AndroidJvmAlignPatch.repairAfterEvaluateConflictIfNeeded(
          projectRoot: root,
          log: log,
        );
      }
      if (!fixed && weakKts) {
        fixed = await AndroidJvmAlignPatch.upgradeWeakKtsBlockIfNeeded(
          projectRoot: root,
          log: log,
        );
      }
      if (!fixed) {
        fixed = await AndroidJvmAlignPatch.applyIfNeeded(
          projectRoot: root,
          log: log,
        );
      }
      if (!fixed) skip = '이미 패치됨 또는 android/ 없음';
    }

    out.add(
      ProjectBuildHealthFinding(
        projectRoot: root,
        projectLabel: label,
        kind: kind,
        koTitle: weakKts
            ? 'Android JVM — Kotlin이 afterEvaluate 밖'
            : 'Android JVM 1.8 vs Kotlin 21 위험',
        koDetail: weakKts
            ? '플러그인(receive_sharing_intent 등) 빌드 시 Gradle이 깨질 수 있어요.'
            : 'android/build.gradle(.kts)에 JVM 17 정렬이 없어요.',
        autoFixable: true,
        fixed: fixed,
        fixSkippedReason: skip,
      ),
    );
    if (fixed) {
      log('▌ ✓ $label — Android JVM 정렬 적용');
    }
  }

  static Future<void> _checkNativeApple({
    required FlutterProject project,
    required void Function(String line) log,
    required List<ProjectBuildHealthFinding> out,
  }) async {
    final String root = project.rootPath;
    final NativeXcodeLayout? layout = discoverNativeXcodeLayout(root);
    if (layout == null) return;

    final AppleSigningRequirementsReport signing =
        await AppleSigningRequirementsProbe.probe(root);

    if (signing.blocksAdHocSigning) {
      out.add(
        ProjectBuildHealthFinding(
          projectRoot: root,
          projectLabel: project.folderName,
          kind: ProjectBuildHealthKind.iosNetworkExtensionSigning,
          koTitle: 'VPN / Network Extension — 유료 Team 서명',
          koDetail: signing.koSummaryOneLine(),
          autoFixable: false,
        ),
      );
      log(
        '▌ ⚠ ${project.folderName} — Network Extension: Xcode Team·Developer Program '
        '(자동 수정 불가)',
      );
    }

    final bool iosOnly = signing.blocksAdHocSigning ||
        project.iosBundleIds.isNotEmpty;
    if (iosOnly && project.macosBundleIds.isEmpty) {
      out.add(
        ProjectBuildHealthFinding(
          projectRoot: root,
          projectLabel: project.folderName,
          kind: ProjectBuildHealthKind.iosNativeNeedsPhone,
          koTitle: 'Mac 탭 Terminal → iPhone 설치',
          koDetail:
              '네이티브 iOS 앱은 Mac에서 실행 불가. USB iPhone + Delete Fix iPhone 탭 재설치.',
          autoFixable: false,
        ),
      );
    }
  }
}

/// Terminal / APK launch preflight (fixes only, no UI).
abstract final class ProjectBuildPreflight {
  ProjectBuildPreflight._();

  static Future<int> applyBeforeTerminal({
    required FlutterProject project,
    void Function(String line)? log,
  }) async {
    final void Function(String line) put = log ?? ((_) {});
    final ProjectBuildHealthReport r = await ProjectBuildHealth.runForProject(
      project: project,
      log: put,
      applyFixes: true,
    );
    return r.fixedCount;
  }
}
