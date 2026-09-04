import 'dart:async';
import 'dart:io';

import 'failure_patterns.dart';
import 'flutter_ios_device_id_resolver.dart';
import 'flutter_ios_project_safety.dart';
import 'iphone_storage_probe.dart';
import 'jobs.dart';
import 'project_ios_install_script.dart';

/// In-app **Profile** build + devicectl install (Isle `install_iphone.sh` parity).
abstract final class IosProfileDevFastPath {
  IosProfileDevFastPath._();

  static const String capability = 'ios_profile_dev_fast_path';

  static bool matchesFailureLog(String logText) {
    return failureLogLooksLikeTerminalIosReleaseBuildFailed(logText) ||
        failureLogLooksLikeTerminalBuildExitedBeforeFlutterBuild(logText);
  }

  static void startFromFailedJob(
    Job failedJob, {
    String? deviceId,
  }) {
    unawaited(_startAsync(failedJob, deviceId: deviceId));
  }

  static Future<void> _startAsync(
    Job failedJob, {
    String? deviceId,
  }) async {
    final String? rawRoot = inferProjectRootFromJobLogLines(failedJob.log);
    if (rawRoot == null || rawRoot.trim().isEmpty) {
      final Job j = JobController.instance.add(
        title: 'Profile 빌드 (개발용)',
        subtitle: '경로 없음',
      );
      j.appendLine('✗ 로그에서 프로젝트 루트를 찾지 못했어요.');
      j.finishFailed();
      return;
    }
    final String resolved =
        (await resolveFlutterIosProjectRootForBuild(rawRoot.trim())) ??
            rawRoot.trim();
    if (!await isSafeFlutterProjectRootForDestructiveIosCommands(resolved)) {
      final Job j = JobController.instance.add(
        title: 'Profile 빌드 (개발용)',
        subtitle: '안전 검사 실패',
      );
      j.finishFailed();
      return;
    }

    String? did = deviceId?.trim();
    did ??= inferDeviceIdFromJobLogLines(failedJob.log);
    if (did == null || did.isEmpty) {
      final Job j = JobController.instance.add(
        title: 'Profile 빌드 (개발용)',
        subtitle: resolved.split(Platform.pathSeparator).last,
      );
      j.appendLine('✗ iPhone device ID 없음 — 상단에서 기기를 선택하세요.');
      j.finishFailed();
      return;
    }

    final String? projectScript =
        ProjectIosInstallScript.findRelativePathSync(resolved);
    if (projectScript != null) {
      await ProjectIosInstallScript.runInAppJob(
        projectRoot: resolved,
        relativePath: projectScript,
        deviceId: did,
      );
      return;
    }

    final Job job = JobController.instance.add(
      title: 'Profile 빌드 (개발용)',
      subtitle: resolved.split(Platform.pathSeparator).last,
    );
    job.appendLine(
      '▌ Terminal **release** 실패 → `flutter build ios --profile` + devicectl',
    );
    job.appendLine('▌ device: $did');

    final String flutterBin = await _whichFlutter(job);
    job.appendLine('▌ flutter pub get');
    final int pub = await job.run(
      flutterBin,
      <String>['pub', 'get'],
      workingDirectory: resolved,
    );
    if (pub != 0) {
      job.appendLine('✗ pub get 실패 (exit $pub)');
      job.finishFailed();
      return;
    }

    job.appendLine('▌ flutter build ios --profile');
    final int build = await job.run(
      flutterBin,
      <String>['build', 'ios', '--profile'],
      workingDirectory: resolved,
    );
    if (build != 0) {
      job.appendLine('✗ profile 빌드 실패 (exit $build)');
      job.finishFailed();
      return;
    }

    final String? app = await _findRunnerApp(resolved);
    if (app == null) {
      job.appendLine('✗ Runner.app 없음 (build/ios/*/Runner.app)');
      job.finishFailed();
      return;
    }
    job.appendLine('▌ artifact: $app');

    job.appendLine('▌ devicectl install…');
    final int inst = await job.run(
      'xcrun',
      <String>[
        'devicectl',
        'device',
        'install',
        'app',
        '--device',
        did,
        app,
      ],
      workingDirectory: resolved,
    );
    if (inst != 0) {
      job.appendLine('✗ 설치 실패 (exit $inst)');
      job.finishFailed();
      return;
    }

    final String bundle = await _readBundleId(app) ?? '';
    if (bundle.isEmpty) {
      job.appendLine('✓ 설치 완료 (번들 ID 읽기 실패 — 홈에서 실행)');
      job.finishSuccess();
      return;
    }

    job.appendLine('▌ launch…');
    final int launch = await job.run(
      'xcrun',
      <String>[
        'devicectl',
        'device',
        'process',
        'launch',
        '--device',
        did,
        bundle,
      ],
      workingDirectory: resolved,
    );
    if (launch == 0) {
      job.appendLine('✓ Profile 설치·실행 완료');
      job.finishSuccess();
    } else {
      job.appendLine('▌ 설치는 완료 — 자동 실행만 실패 (홈에서 앱 실행)');
      job.finishSuccess();
    }
  }

  static Future<String> _whichFlutter(Job job) async {
    final ProcessResult w =
        await Process.run('which', <String>['flutter'], runInShell: false);
    if (w.exitCode == 0) {
      final String p = w.stdout.toString().trim();
      if (p.isNotEmpty) return p;
    }
    for (final String p in <String>[
      '/opt/homebrew/bin/flutter',
      '/usr/local/bin/flutter',
    ]) {
      if (await File(p).exists()) return p;
    }
    return 'flutter';
  }

  static Future<String?> _findRunnerApp(String root) async {
    for (final String rel in <String>[
      'build/ios/iphoneos/Runner.app',
      'build/ios/Profile-iphoneos/Runner.app',
      'build/ios/Release-iphoneos/Runner.app',
    ]) {
      final Directory d = Directory('$root/$rel');
      if (await d.exists()) return d.path;
    }
    return null;
  }

  static Future<String?> _readBundleId(String appPath) async {
    final ProcessResult r = await Process.run(
      '/usr/libexec/PlistBuddy',
      <String>[
        '-c',
        'Print :CFBundleIdentifier',
        '$appPath/Info.plist',
      ],
    );
    if (r.exitCode != 0) return null;
    final String id = r.stdout.toString().trim();
    return id.isEmpty ? null : id;
  }
}
