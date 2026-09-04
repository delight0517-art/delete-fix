import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ios_terminal_build_orchestrator.dart';
import 'jobs.dart';

/// Discovers project-owned rebuild routes from `version.json` → `rebuild` map.
///
/// RiseSync-style native iOS projects ship `scripts/rebuild.sh native-ios-device`
/// which delegates to a self-heal install script (no `-parallelizeTargets YES`
/// xcodebuild bug, ios-deploy fallback, etc.).
abstract final class ProjectRebuildScript {
  ProjectRebuildScript._();

  static const String capability = 'project_rebuild_script';

  /// Default iPhone device rebuild target in RiseSync-style `version.json`.
  static const String nativeIosDeviceTarget = 'native-ios-device';

  static const String _rebuildEntry = 'scripts/rebuild.sh';

  /// Parsed route for [nativeIosDeviceTarget], or null when unavailable.
  static Future<ProjectRebuildRoute?> resolveNativeIosDeviceRoute(
    String projectRoot,
  ) async {
    final ProjectRebuildRoute? fromVersion =
        await _resolve(projectRoot, nativeIosDeviceTarget);
    if (fromVersion != null) return fromVersion;
    return _resolveConventionalSelfHealInstall(projectRoot);
  }

  static ProjectRebuildRoute? findNativeIosDeviceRouteSync(String projectRoot) {
    final ProjectRebuildRoute? fromVersion =
        _resolveSync(projectRoot, nativeIosDeviceTarget);
    if (fromVersion != null) return fromVersion;
    return _resolveConventionalSelfHealInstallSync(projectRoot);
  }

  static const String _conventionalSelfHealInstall =
      'scripts/self-heal-install.sh';

  static Future<ProjectRebuildRoute?> _resolveConventionalSelfHealInstall(
    String projectRoot,
  ) async {
    final String root = projectRoot.trim();
    if (root.isEmpty) return null;
    if (!await File('$root/$_conventionalSelfHealInstall').exists()) {
      return null;
    }
    final bool hasRebuildSh = await File('$root/$_rebuildEntry').exists();
    return ProjectRebuildRoute(
      projectRoot: root,
      target: nativeIosDeviceTarget,
      scriptRelativePath: _conventionalSelfHealInstall,
      usesRebuildSh: hasRebuildSh,
    );
  }

  static ProjectRebuildRoute? _resolveConventionalSelfHealInstallSync(
    String projectRoot,
  ) {
    final String root = projectRoot.trim();
    if (root.isEmpty) return null;
    if (!File('$root/$_conventionalSelfHealInstall').existsSync()) {
      return null;
    }
    final bool hasRebuildSh = File('$root/$_rebuildEntry').existsSync();
    return ProjectRebuildRoute(
      projectRoot: root,
      target: nativeIosDeviceTarget,
      scriptRelativePath: _conventionalSelfHealInstall,
      usesRebuildSh: hasRebuildSh,
    );
  }

  static Future<ProjectRebuildRoute?> _resolve(
    String projectRoot,
    String target,
  ) async {
    final String root = projectRoot.trim();
    if (root.isEmpty) return null;
    try {
      final File versionFile = File('$root/version.json');
      if (!await versionFile.exists()) return null;
      final Object? decoded = jsonDecode(await versionFile.readAsString());
      if (decoded is! Map) return null;
      final Object? rebuild = decoded['rebuild'];
      if (rebuild is! Map) return null;
      final String? scriptRel = rebuild[target]?.toString().trim();
      if (scriptRel == null || scriptRel.isEmpty) return null;
      if (!await File('$root/$scriptRel').exists()) return null;
      final bool hasRebuildSh = await File('$root/$_rebuildEntry').exists();
      return ProjectRebuildRoute(
        projectRoot: root,
        target: target,
        scriptRelativePath: scriptRel,
        usesRebuildSh: hasRebuildSh,
      );
    } catch (_) {
      return null;
    }
  }

  static ProjectRebuildRoute? _resolveSync(String projectRoot, String target) {
    final String root = projectRoot.trim();
    if (root.isEmpty) return null;
    try {
      final File versionFile = File('$root/version.json');
      if (!versionFile.existsSync()) return null;
      final Object? decoded = jsonDecode(versionFile.readAsStringSync());
      if (decoded is! Map) return null;
      final Object? rebuild = decoded['rebuild'];
      if (rebuild is! Map) return null;
      final String? scriptRel = rebuild[target]?.toString().trim();
      if (scriptRel == null || scriptRel.isEmpty) return null;
      if (!File('$root/$scriptRel').existsSync()) return null;
      final bool hasRebuildSh = File('$root/$_rebuildEntry').existsSync();
      return ProjectRebuildRoute(
        projectRoot: root,
        target: target,
        scriptRelativePath: scriptRel,
        usesRebuildSh: hasRebuildSh,
      );
    } catch (_) {
      return null;
    }
  }

  /// Terminal body: delegate to project `rebuild.sh` (preferred) or direct script.
  static IosTerminalBuildBundle terminalBuildBundle({
    required String projectRoot,
    required ProjectRebuildRoute route,
    required String coreDeviceUuid,
  }) {
    final String qRoot = _shellQuote(projectRoot);
    final String qDev = _shellQuote(coreDeviceUuid.trim());
    final String qTarget = _shellQuote(route.target);
    final String qScript = _shellQuote(route.scriptRelativePath);
    final String invoke = route.usesRebuildSh
        ? '/bin/bash scripts/rebuild.sh $qTarget'
        : '/bin/bash $qScript';

    final String body = '''
echo "▶ Delete Fix · 프로젝트 검증 빌드·설치 경로 (version.json)"
echo "▌ target=$qTarget"
echo "▌ script=$qScript"
${route.usesRebuildSh ? 'echo "▌ entry=$_rebuildEntry → $qScript"' : ''}
echo "▌ (self-heal-install · parallelizeTargets·devicectl 이슈 우회)"
echo "▌ Delete Fix가 Delete Fix 생성 xcodebuild 스크립트 대신 이 경로를 사용합니다"
DELETEFIX_CANONICAL_ROOT=$qRoot
cd $qRoot
export DEVICE_ID=$qDev
export DELETEFIX_DEVICE_ID=$qDev
$invoke
''';

    return IosTerminalBuildBundle(
      bashBody: body.trimRight(),
      buildRoot: projectRoot,
      canonicalRoot: projectRoot,
      usedMirror: false,
    );
  }

  static String buttonLabel(ProjectRebuildRoute route) =>
      '프로젝트 rebuild (${route.target})';

  static Future<void> runInAppJob({
    required ProjectRebuildRoute route,
    String? deviceId,
    void Function(String line)? log,
  }) async {
    final Job job = JobController.instance.add(
      title: '프로젝트 rebuild',
      subtitle: route.target,
    );
    job.appendLine('▌ 프로젝트: ${route.projectRoot}');
    job.appendLine('▌ target: ${route.target}');
    job.appendLine('▌ script: ${route.scriptRelativePath}');
    if (deviceId != null && deviceId.isNotEmpty) {
      job.appendLine('▌ device: $deviceId');
    }
    job.appendLine(
      '▌ Delete Fix · version.json 검증 경로 (self-heal install)',
    );
    try {
      final List<String> args = route.usesRebuildSh
          ? <String>['scripts/rebuild.sh', route.target]
          : <String>[route.scriptRelativePath];
      final Map<String, String> env = <String, String>{
        if (deviceId != null && deviceId.trim().isNotEmpty)
          'DEVICE_ID': deviceId.trim(),
        if (deviceId != null && deviceId.trim().isNotEmpty)
          'DELETEFIX_DEVICE_ID': deviceId.trim(),
      };
      final int code = await job.run(
        '/bin/bash',
        args,
        workingDirectory: route.projectRoot,
        environment: env,
      );
      if (code == 0) {
        job.appendLine('✓ 프로젝트 rebuild 완료');
        job.finishSuccess();
      } else {
        job.appendLine('✗ 종료 코드 $code');
        job.finishFailed();
      }
    } catch (e) {
      job.appendLine('✗ $e');
      job.finishFailed();
    }
  }

  static void startFromFailedJob(
    Job failedJob, {
    required String projectRoot,
    String? deviceId,
  }) {
    final ProjectRebuildRoute? route =
        findNativeIosDeviceRouteSync(projectRoot);
    if (route == null) return;
    unawaited(runInAppJob(route: route, deviceId: deviceId));
  }

  static String _shellQuote(String s) {
    if (s.isEmpty) return "''";
    return "'${s.replaceAll("'", "'\\''")}'";
  }
}

class ProjectRebuildRoute {
  const ProjectRebuildRoute({
    required this.projectRoot,
    required this.target,
    required this.scriptRelativePath,
    required this.usesRebuildSh,
  });

  final String projectRoot;
  final String target;
  final String scriptRelativePath;
  final bool usesRebuildSh;

  String get labelKo => usesRebuildSh
      ? 'scripts/rebuild.sh $target'
      : scriptRelativePath;
}
