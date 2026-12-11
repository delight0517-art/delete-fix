import 'dart:io';

import 'ios_cocoapods_prepare.dart';
import 'ios_flutter_cocoapods_env.dart';

/// Aggressive CocoaPods repair for Delete Fix GUI builds: symlinks, xcconfig,
/// admin prompt, and Terminal fallback so Flutter's `which pod` / LANG-only
/// `pod --version` checks pass without manual Terminal copy-paste.
class IosCocoaPodsAutoRepair {
  IosCocoaPodsAutoRepair._();

  static const String _userBinSuffix =
      'Library/Caches/DeleteFix/bin';

  /// User-writable `pod` shim directory (prepended to job PATH).
  static String? userToolBinDir() {
    final String? home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    return '$home/$_userBinSuffix';
  }

  static bool _adminSymlinkAttemptedThisProcess = false;
  static bool _terminalFallbackAttemptedThisProcess = false;

  /// Runs all repair steps; returns true when LANG-only `pod --version` works.
  static Future<bool> runAggressiveRepair({
    required String projectRoot,
    required String podBin,
    required void Function(String line) log,
    bool allowAdminPrompt = true,
    bool allowTerminalFallback = true,
  }) async {
    log('▌ ─── CocoaPods 자동 복구 (detect → repair) ───');

    await _ensureUserCacheBinPod(podBin, log);
    final bool xcPatched = await patchFlutterIosPodsXcconfig(
      projectRoot,
      log: log,
    );
    if (xcPatched) {
      log('▌ ✓ ios/Flutter/*.xcconfig 에 Pods include 추가');
    }

    await FlutterIosCocoaPodsEnv.tryInstallPodStandardSymlink(podBin, log: log);

    if (await _langOnlyPodWorks()) {
      log('▌ ✓ Flutter LANG-only `pod --version` 검사 통과');
      return true;
    }

    if (allowAdminPrompt && !_adminSymlinkAttemptedThisProcess) {
      _adminSymlinkAttemptedThisProcess = true;
      final bool adminOk = await _installUsrLocalPodViaAdmin(podBin, log);
      if (adminOk && await _langOnlyPodWorks()) {
        return true;
      }
    }

    if (allowTerminalFallback && !_terminalFallbackAttemptedThisProcess) {
      _terminalFallbackAttemptedThisProcess = true;
      log(
        '▌ 터미널을 열어 `sudo ln -sf` 를 실행합니다 (관리자 비밀번호 입력) '
        '완료 후 Delete Fix에서 「재설치」를 다시 누르세요.',
      );
      await _openTerminalWithSymlinkCommand(podBin);
    }

    return await _langOnlyPodWorks();
  }

  /// Ensures `ios/Flutter/{Debug,Release,Profile}.xcconfig` include Pods-Runner.
  static Future<bool> patchFlutterIosPodsXcconfig(
    String projectRoot, {
    void Function(String line)? log,
  }) async {
    bool changed = false;
    for (final String mode in <String>['Debug', 'Release', 'Profile']) {
      final File file = File('$projectRoot/ios/Flutter/$mode.xcconfig');
      if (!await file.exists()) continue;
      final String includeFile =
          'Pods/Target Support Files/Pods-Runner/Pods-Runner.${mode.toLowerCase()}.xcconfig';
      final String includeLine = '#include? "$includeFile"';
      String content = await file.readAsString();
      if (content.contains('Pods/Target Support Files/Pods-')) continue;
      content = '$includeLine\n$content';
      await file.writeAsString(content);
      changed = true;
      log?.call('▌ ✓ 패치: ios/Flutter/$mode.xcconfig → Pods include');
    }
    return changed;
  }

  static Future<void> _ensureUserCacheBinPod(
    String podBin,
    void Function(String line) log,
  ) async {
    final String? home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return;
    final Directory bin = Directory('$home/$_userBinSuffix');
    await bin.create(recursive: true);
    final Link link = Link('${bin.path}/pod');
    try {
      if (await link.exists()) {
        if (await link.target() == podBin) return;
        await link.delete();
      }
    } on FileSystemException {
      try {
        await link.delete();
      } catch (_) {}
    }
    await link.create(podBin);
    log('▌ ✓ 사용자 shim: `${bin.path}/pod`');
  }

  static Future<bool> _langOnlyPodWorks() async {
    try {
      final ProcessResult ver = await Process.run(
        'pod',
        <String>['--version'],
        environment: <String, String>{'LANG': 'en_US.UTF-8'},
        runInShell: false,
      );
      if (ver.exitCode != 0) return false;
      final String t = ver.stdout.toString().trim();
      return t.isNotEmpty && RegExp(r'^[0-9]').hasMatch(t);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _installUsrLocalPodViaAdmin(
    String podBin,
    void Function(String line) log,
  ) async {
    if (await File('/usr/local/bin/pod').exists()) {
      try {
        final Link l = Link('/usr/local/bin/pod');
        if (await l.target() == podBin) {
          log('▌ ✓ `/usr/local/bin/pod` 이미 올바른 symlink');
          return true;
        }
      } catch (_) {}
    }

    log(
      '▌ macOS **관리자 비밀번호** 창: `/usr/local/bin/pod` symlink '
      '(Flutter LANG-only 검사용, Mac당 한 번)',
    );
    final String shell = _escapeAppleScriptString(
      'mkdir -p /usr/local/bin && ln -sf ${_shellQuote(podBin)} /usr/local/bin/pod',
    );
    final ProcessResult r = await Process.run(
      'osascript',
      <String>[
        '-e',
        'do shell script "$shell" with administrator privileges',
      ],
    );
    if (r.exitCode == 0) {
      log('▌ ✓ 관리자 symlink 완료: `/usr/local/bin/pod`');
      return true;
    }
    final String err = '${r.stderr}${r.stdout}'.trim();
    if (err.contains('User canceled') || err.contains('-128')) {
      log('▌ 관리자 symlink 취소됨 — 터미널 자동 실행으로 이어갑니다.');
    } else if (err.isNotEmpty) {
      log('▌ ✗ 관리자 symlink 실패: $err');
    } else {
      log('▌ ✗ 관리자 symlink 실패 (exit ${r.exitCode})');
    }
    return false;
  }

  static Future<void> _openTerminalWithSymlinkCommand(String podBin) async {
    final String cmd =
        'sudo ln -sf ${_shellQuote(podBin)} /usr/local/bin/pod && '
        'echo "✓ /usr/local/bin/pod ready — Delete Fix에서 재설치를 다시 누르세요."';
    final String escaped = _escapeAppleScriptString(cmd);
    await Process.run(
      'osascript',
      <String>[
        '-e',
        '''
tell application "Terminal"
  activate
  do script "$escaped"
end tell
''',
      ],
    );
  }

  static String _shellQuote(String value) {
    if (value.isEmpty) return "''";
    return "'${value.replaceAll("'", r"'\''")}'";
  }

  static String _escapeAppleScriptString(String value) {
    return value
        .replaceAll('\\', '\\\\')
        .replaceAll('"', '\\"');
  }

  /// Quick detect: can we run `pod` the way Flutter does?
  static Future<bool> flutterWillSeeCocoaPods(Map<String, String> env) async {
    final CocoaPodsFlutterProbe p = await FlutterIosCocoaPodsEnv.probe(env);
    return p.flutterWillAccept;
  }

  /// macOS administrator password prompt → `/usr/local/bin/pod` symlink.
  static Future<bool> promptAdminSymlink(
    String podBin, {
    required void Function(String line) log,
  }) =>
      _installUsrLocalPodViaAdmin(podBin, log);

  /// Opens Terminal.app with `sudo ln -sf … /usr/local/bin/pod`.
  static Future<void> openTerminalSymlink(String podBin) =>
      _openTerminalWithSymlinkCommand(podBin);

  /// Resolves pod binary and runs [runAggressiveRepair] when Flutter would fail.
  static Future<Map<String, String>> repairEnvironmentIfNeeded({
    required Map<String, String> env,
    required String projectRoot,
    required void Function(String line) log,
  }) async {
    if (await flutterWillSeeCocoaPods(env)) return env;

    final String? podBin =
        env['DELETE_FIX_POD_EXECUTABLE'] ??
        await IosCocoaPodsPrepare.resolvePodExecutable(env);
    if (podBin == null) return env;

    await runAggressiveRepair(
      projectRoot: projectRoot,
      podBin: podBin,
      log: log,
    );
    return FlutterIosCocoaPodsEnv.augment(env, log: log);
  }
}
