import 'dart:io';

import 'mac_disk_space_recovery.dart';

/// Runs `pod install` before `flutter build ios` (GUI apps often lack `pod` on PATH).
class IosCocoaPodsPrepare {
  IosCocoaPodsPrepare._();

  /// Resolves `pod` using [env] (Homebrew + login-shell paths).
  static Future<String?> resolvePodExecutable(Map<String, String> env) async {
    try {
      final ProcessResult which = await Process.run(
        'which',
        <String>['pod'],
        environment: env,
        runInShell: false,
      );
      if (which.exitCode == 0) {
        final String p = which.stdout.toString().trim();
        if (p.isNotEmpty && await File(p).exists()) return p;
      }
    } catch (_) {}
    for (final String candidate in <String>[
      '/opt/homebrew/bin/pod',
      '/usr/local/bin/pod',
    ]) {
      if (await File(candidate).exists()) return candidate;
    }
    final String? home = env['HOME'] ?? Platform.environment['HOME'];
    if (home != null) {
      try {
        final Directory gemRoot = Directory('$home/.gem/ruby');
        if (await gemRoot.exists()) {
          await for (final FileSystemEntity v in gemRoot.list(followLinks: false)) {
            if (v is! Directory) continue;
            final String pod = '${v.path}/bin/pod';
            if (await File(pod).exists()) return pod;
          }
        }
      } catch (_) {}
    }
    return null;
  }

  /// Runs `pod install` under `projectRoot/ios` when a Podfile exists.
  static Future<bool> ensurePodsInstalled({
    required void Function(String line) log,
    required Future<int> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
    }) run,
    required String projectRoot,
    required Map<String, String> env,
    bool repoUpdate = false,
  }) async {
    final File podfile = File('$projectRoot/ios/Podfile');
    if (!await podfile.exists()) return true;

    final String? podBin = await resolvePodExecutable(env);
    if (podBin == null) {
      log(
        '▌ ✗ `pod` 를 찾지 못했습니다. Delete Fix가 PATH에 /opt/homebrew/bin 을 '
        '넣었는데도 없으면 `brew install cocoapods` 후 다시 시도하세요.',
      );
      return false;
    }

    if (!await MacDiskSpaceRecovery.ensureSpaceForIosBuild(
      log: log,
      projectBuildRoot: projectRoot,
    )) {
      return false;
    }

    final File podLock = File('$projectRoot/ios/Podfile.lock');
    final File manifest = File('$projectRoot/ios/Pods/Manifest.lock');
    if (await podLock.exists() && await manifest.exists()) {
      try {
        final String a = await podLock.readAsString();
        final String b = await manifest.readAsString();
        if (a.isNotEmpty && a == b) {
          log(
            '▌ 자동 속도: `Podfile.lock` = `Pods/Manifest.lock` — '
            'CocoaPods 이미 동기화됨, `pod install` 생략',
          );
          return true;
        }
      } catch (_) {/* fall through to pod install */}
    }

    log('▌ CocoaPods: `$podBin`');
    return _runPodInstallOnce(
      log: log,
      run: run,
      podBin: podBin,
      projectRoot: projectRoot,
      env: env,
      repoUpdate: repoUpdate,
    );
  }

  static Future<bool> _runPodInstallOnce({
    required void Function(String line) log,
    required Future<int> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
    }) run,
    required String podBin,
    required String projectRoot,
    required Map<String, String> env,
    required bool repoUpdate,
  }) async {
    log(
      '▌ pod install${repoUpdate ? ' --repo-update' : ''} (ios/) — '
      'Flutter 빌드 전에 실행합니다.',
    );
    final List<String> args = repoUpdate
        ? <String>['install', '--repo-update']
        : <String>['install'];
    final int code = await run(
      podBin,
      args,
      workingDirectory: '$projectRoot/ios',
      environment: env,
    );
    if (code != 0) {
      log('▌ ✗ pod install 실패 (exit $code)');
      return false;
    }
    log('▌ ✓ pod install 완료');
    return true;
  }

  /// After a failed install, cleans Mac dev caches and retries once when the
  /// log tail looks like ENOSPC / disk full.
  static Future<bool> retryAfterDiskCleanupIfNeeded({
    required void Function(String line) log,
    required Future<int> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
    }) run,
    required String projectRoot,
    required Map<String, String> env,
    required String recentLogText,
    bool repoUpdate = false,
  }) async {
    if (!await MacDiskSpaceRecovery.shouldAttemptIosDiskRecovery(
      recentLogText,
    )) {
      return false;
    }
    log(
      '▌ ─── 자동 복구: 디스크 부족 → 캐시 정리 후 pod install 재시도 ───',
    );
    await MacDiskSpaceRecovery.runDeveloperCacheCleanup(
      log: log,
      projectBuildRoot: projectRoot,
    );
    final String? podBin = await resolvePodExecutable(env);
    if (podBin == null) return false;
    return _runPodInstallOnce(
      log: log,
      run: run,
      podBin: podBin,
      projectRoot: projectRoot,
      env: env,
      repoUpdate: repoUpdate,
    );
  }
}
