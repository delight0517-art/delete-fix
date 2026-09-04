import 'dart:async';
import 'dart:io';

import 'ios_terminal_build_orchestrator.dart';
import 'jobs.dart';

/// Detects and runs a project-owned thin iPhone install script
/// (e.g. Isle `tool/install_iphone.sh` — profile + devicectl).
abstract final class ProjectIosInstallScript {
  ProjectIosInstallScript._();

  static const String capability = 'project_install_script';

  /// Relative paths searched under [projectRoot] (first match wins).
  static const List<String> candidateRelativePaths = <String>[
    'scripts/install-device-native.sh',
    'tool/install_iphone.sh',
    'scripts/install_iphone.sh',
    'tool/install_ios.sh',
  ];

  /// First existing script relative path, or null.
  static String? findRelativePathSync(String projectRoot) {
    for (final String rel in candidateRelativePaths) {
      if (File('$projectRoot/$rel').existsSync()) return rel;
    }
    return null;
  }

  static Future<String?> findRelativePath(String projectRoot) async {
    for (final String rel in candidateRelativePaths) {
      if (await File('$projectRoot/$rel').exists()) return rel;
    }
    return null;
  }

  static String? absolutePath(String projectRoot, String relativePath) {
    final String abs = '$projectRoot/$relativePath';
    return File(abs).existsSync() ? abs : null;
  }

  /// Human label for iPhone tab buttons.
  static String buttonLabel(String relativePath) =>
      '프로젝트 설치 스크립트 (${relativePath.split('/').last})';

  /// Thin Terminal body for project-owned install script.
  static IosTerminalBuildBundle terminalBuildBundle({
    required String projectRoot,
    required String relativePath,
    required String coreDeviceUuid,
  }) {
    final String qRoot = _shellQuote(projectRoot);
    final String qDev = _shellQuote(coreDeviceUuid.trim());
    final String qRel = _shellQuote(relativePath);
    final String body = '''
echo "▶ Delete Fix · 프로젝트 설치 스크립트 ($relativePath)"
DELETEFIX_CANONICAL_ROOT=$qRoot
cd $qRoot
export DEVICE=$qDev
export DEVICE_ID=$qDev
export DELETEFIX_DEVICE_ID=$qDev
/bin/bash $qRel $qDev
''';
    return IosTerminalBuildBundle(
      bashBody: body.trimRight(),
      buildRoot: projectRoot,
      canonicalRoot: projectRoot,
      usedMirror: false,
    );
  }

  /// Runs [relativePath] under [projectRoot] with optional [deviceId] argv[1].
  static Future<void> runInAppJob({
    required String projectRoot,
    required String relativePath,
    String? deviceId,
    void Function(String line)? log,
  }) async {
    final String? abs = absolutePath(projectRoot, relativePath);
    if (abs == null) {
      log?.call('✗ 프로젝트 설치 스크립트 없음: $relativePath');
      return;
    }
    final Job job = JobController.instance.add(
      title: '프로젝트 설치 스크립트',
      subtitle: relativePath.split('/').last,
    );
    job.appendLine('▌ 경로: $abs');
    job.appendLine('▌ 프로젝트: $projectRoot');
    if (deviceId != null && deviceId.isNotEmpty) {
      job.appendLine('▌ device: $deviceId');
    }
    job.appendLine(
      '▌ Delete Fix 우회 · `flutter build ios --profile` + devicectl (검증된 얇은 경로)',
    );
    try {
      final List<String> args = <String>[abs];
      if (deviceId != null && deviceId.trim().isNotEmpty) {
        args.add(deviceId.trim());
      }
      final int code = await job.run(
        '/bin/bash',
        args,
        workingDirectory: projectRoot,
      );
      if (code == 0) {
        job.appendLine('✓ 프로젝트 설치 스크립트 완료');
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
    final String? rel = findRelativePathSync(projectRoot);
    if (rel == null) return;
    unawaited(runInAppJob(
      projectRoot: projectRoot,
      relativePath: rel,
      deviceId: deviceId,
    ));
  }

  static String _shellQuote(String s) {
    if (s.isEmpty) return "''";
    return "'${s.replaceAll("'", "'\\''")}'";
  }
}
