import 'dart:io';

import 'job_silence_phase.dart';

import 'flutter_ios_space_safe_build_link.dart';
import 'ios_cocoapods_auto_repair.dart';
import 'ios_cocoapods_prepare.dart';
import 'terminal_script_header.dart';

/// Makes Flutter's internal `which pod` / `pod --version` checks succeed from
/// the Delete Fix GUI (Flutter only uses `which`, not absolute paths).
///
/// When `which pod` fails, runs `flutter build` via a generated **`/bin/bash`**
/// script with a fixed PATH (avoids broken `zsh -l` + quoted `$PATH` bugs that
/// yield `env: bash: No such file or directory`).
class FlutterIosCocoaPodsEnv {
  FlutterIosCocoaPodsEnv._();

  static const String _shimsRootSuffix =
      'Library/Caches/DeleteFix/tool_shims';

  static const String _scriptsRootSuffix =
      'Library/Caches/DeleteFix/flutter_ios_build_scripts';

  static const String _standardPathTail =
      '/usr/bin:/bin:/usr/sbin:/sbin';

  /// Keys safe to pass into generated bash scripts (never Cursor/IDE noise).
  static const Set<String> _scriptExportKeys = <String>{
    'FLUTTER_APPLICATION_PATH',
    'DELETE_FIX_FORCE_IOS_PATHS',
    'DELETE_FIX_CANONICAL_ROOT',
    'FLUTTER_ROOT',
    'LANG',
    'LC_ALL',
    'COCOAPODS_DISABLE_STATS',
    'HOME',
    'USER',
  };

  /// Result of probing the same way Flutter's [CocoaPods] class does.
  static Future<CocoaPodsFlutterProbe> probe(Map<String, String> env) async {
    final Map<String, String> checkEnv = Map<String, String>.from(env);
    checkEnv['LANG'] = 'en_US.UTF-8';

    // GUI sandbox: absolute resolve first (same as `pod install` in Delete Fix).
    String? whichPath = await IosCocoaPodsPrepare.resolvePodExecutable(checkEnv);
    bool whichOk =
        whichPath != null && await File(whichPath).exists();

    if (!whichOk) {
      try {
        final String whichBin = await _resolveWhichExecutable(checkEnv);
        final ProcessResult which = await Process.run(
          whichBin,
          <String>['pod'],
          environment: checkEnv,
          runInShell: false,
        );
        whichOk = which.exitCode == 0;
        if (whichOk) {
          whichPath = which.stdout.toString().trim();
          if (whichPath.isEmpty || !await File(whichPath).exists()) {
            whichOk = false;
            whichPath = null;
          }
        }
      } catch (_) {
        whichOk = false;
      }
    }

    if (!whichOk) {
      return CocoaPodsFlutterProbe(
        flutterWillAccept: false,
        status: CocoaPodsFlutterProbeStatus.notInstalled,
        whichPath: whichPath,
      );
    }

    String? versionText;
    try {
      final ProcessResult ver = await Process.run(
        whichPath!,
        <String>['--version'],
        environment: checkEnv,
        runInShell: false,
      );
      if (ver.exitCode == 0) {
        versionText = ver.stdout.toString().trim();
      }
    } catch (_) {}

    // Flutter runs `pod --version` with ONLY `LANG` (no PATH). Homebrew `pod`
    // is invisible unless it lives on a default search path (e.g. symlink).
    final String? langOnlyVersion = await _probeLangOnlyPodVersion();
    if (langOnlyVersion == null || langOnlyVersion.isEmpty) {
      return CocoaPodsFlutterProbe(
        flutterWillAccept: false,
        status: CocoaPodsFlutterProbeStatus.brokenInstall,
        whichPath: whichPath,
        versionText: versionText,
        langOnlyVersionFails: true,
      );
    }
    versionText ??= langOnlyVersion;

    if (versionText == null || versionText.isEmpty) {
      return CocoaPodsFlutterProbe(
        flutterWillAccept: false,
        status: CocoaPodsFlutterProbeStatus.brokenInstall,
        whichPath: whichPath,
        versionText: versionText,
      );
    }

    final RegExp digits = RegExp(r'^[0-9]+(\.[0-9]+)*');
    if (!digits.hasMatch(versionText.split(RegExp(r'\s')).first)) {
      return CocoaPodsFlutterProbe(
        flutterWillAccept: false,
        status: CocoaPodsFlutterProbeStatus.unknownVersion,
        whichPath: whichPath,
        versionText: versionText,
      );
    }

    return CocoaPodsFlutterProbe(
      flutterWillAccept: true,
      status: CocoaPodsFlutterProbeStatus.ok,
      whichPath: whichPath,
      versionText: versionText,
    );
  }

  /// PATH + UTF-8 + optional shim dir so `which pod` matches Flutter's check.
  static Future<Map<String, String>> augment(
    Map<String, String> base, {
    void Function(String line)? log,
  }) async {
    final Map<String, String> env = Map<String, String>.from(base);
    env['LANG'] = env['LANG']?.trim().isNotEmpty == true
        ? env['LANG']!.trim()
        : 'en_US.UTF-8';
    env['LC_ALL'] = env['LC_ALL']?.trim().isNotEmpty == true
        ? env['LC_ALL']!.trim()
        : 'en_US.UTF-8';
    env['COCOAPODS_DISABLE_STATS'] = 'true';

    _ensureStandardPathTail(env);

    final String? podBin = await IosCocoaPodsPrepare.resolvePodExecutable(env);
    if (podBin == null) {
      log?.call(
        '▌ ⚠ `pod` 실행 파일을 찾지 못했습니다. '
        '`brew install cocoapods` 후 다시 시도하세요.',
      );
      return env;
    }

    final String podDir = File(podBin).parent.path;
    _prependPathDir(env, podDir);

    final String? shimsDir = await _ensurePodShim(podBin);
    if (shimsDir != null) {
      _prependPathDir(env, shimsDir);
    }

    await tryInstallPodStandardSymlink(podBin, log: log);

    final String? userBin = IosCocoaPodsAutoRepair.userToolBinDir();
    if (userBin != null) {
      _prependPathDir(env, userBin);
    }

    env['DELETE_FIX_POD_EXECUTABLE'] = podBin;
    return env;
  }

  /// Probes Flutter's CocoaPods check; repairs PATH/shims; may use bash wrapper.
  static Future<FlutterIosCocoaPodsPrepareResult> ensureFlutterWillSeeCocoaPods({
    required Map<String, String> baseEnv,
    void Function(String line)? log,
    bool allowWrapperHint = true,
    String? iosProjectRootForRepair,
  }) async {
    Map<String, String> env = await augment(baseEnv, log: log);
    if (iosProjectRootForRepair != null) {
      env = await IosCocoaPodsAutoRepair.repairEnvironmentIfNeeded(
        env: env,
        projectRoot: iosProjectRootForRepair,
        log: log ?? (_) {},
      );
    }
    CocoaPodsFlutterProbe p = await probe(env);
    if (p.flutterWillAccept) {
      log?.call(
        '▌ ✓ Flutter CocoaPods 감지: `pod` → `${p.whichPath}`'
        '${p.versionText != null ? ' (${p.versionText})' : ''}',
      );
      return FlutterIosCocoaPodsPrepareResult(
        environment: env,
        probe: p,
        usedBashWrapper: false,
      );
    }

    if (!p.flutterWillAccept &&
        iosProjectRootForRepair != null &&
        (p.langOnlyVersionFails || p.status == CocoaPodsFlutterProbeStatus.notInstalled)) {
      final String? podBin =
          env['DELETE_FIX_POD_EXECUTABLE'] ??
          await IosCocoaPodsPrepare.resolvePodExecutable(env);
      if (podBin != null) {
        await IosCocoaPodsAutoRepair.runAggressiveRepair(
          projectRoot: iosProjectRootForRepair,
          podBin: podBin,
          log: log ?? (_) {},
        );
        env = await augment(env, log: log);
        p = await probe(env);
        if (p.flutterWillAccept) {
          log?.call('▌ ✓ 자동 복구 후 Flutter CocoaPods 검사 통과');
          return FlutterIosCocoaPodsPrepareResult(
            environment: env,
            probe: p,
            usedBashWrapper: false,
          );
        }
      }
    }

    log?.call(
      '▌ Flutter CocoaPods 검사 실패 (${p.status.label}) — PATH·shim 자동 보강',
    );
    env = await augment(baseEnv, log: log);
    p = await probe(env);
    if (p.flutterWillAccept) {
      log?.call('▌ ✓ PATH 보강 후 Flutter CocoaPods 감지 성공');
      return FlutterIosCocoaPodsPrepareResult(
        environment: env,
        probe: p,
        usedBashWrapper: false,
      );
    }

    if (allowWrapperHint) {
      log?.call(
        '▌ 다음 `flutter build`는 **bash 래퍼**(`/bin/bash` + 고정 PATH)로 실행합니다. '
        'GUI 앱 PATH·로그인 셸 \$PATH 오류를 피합니다.',
      );
    }
    return FlutterIosCocoaPodsPrepareResult(
      environment: env,
      probe: p,
      usedBashWrapper: false,
      needsBashWrapperForFlutter: true,
    );
  }

  /// Runs [executable] via a generated bash script (fixed PATH, `/bin/bash`).
  static Future<int> runViaBashWrapper({
    required Future<int> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
      JobSilencePhase silencePhase,
    }) run,
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    void Function(String line)? log,
  }) async {
    final String scriptPath = await _writeBashBuildScript(
      flutterBin: executable,
      arguments: arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    log?.call('▌ bash 래퍼로 flutter 실행 (`/bin/bash` + PATH 고정)');
    log?.call('▌   스크립트: `$scriptPath`');
    return run(
      '/bin/bash',
      <String>[scriptPath],
      workingDirectory: workingDirectory,
      environment: _minimalProcessEnvironment(environment),
      silencePhase: JobSilencePhase.iosCompile,
    );
  }

  @Deprecated('Use runViaBashWrapper')
  static Future<int> runViaLoginShell({
    required Future<int> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
      JobSilencePhase silencePhase,
    }) run,
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    void Function(String line)? log,
  }) =>
      runViaBashWrapper(
        run: run,
        executable: executable,
        arguments: arguments,
        workingDirectory: workingDirectory,
        environment: environment,
        log: log,
      );

  /// Writes a `/bin/bash` + fixed-PATH script for `flutter …` (Terminal pipelines).
  ///
  /// When [replaceShellWithExec] is false, `flutter` runs as a child so a
  /// parent Terminal script can continue to install/launch afterward.
  static Future<String> writeTerminalFlutterBuildScript({
    required String flutterBin,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    bool replaceShellWithExec = false,
  }) =>
      _writeBashBuildScript(
        flutterBin: flutterBin,
        arguments: arguments,
        workingDirectory: workingDirectory,
        environment: environment,
        replaceShellWithExec: replaceShellWithExec,
      );

  static Future<String> _writeBashBuildScript({
    required String flutterBin,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    bool replaceShellWithExec = true,
  }) async {
    final String? home =
        environment['HOME'] ?? Platform.environment['HOME'];
    if (home == null || home.isEmpty) {
      throw StateError('HOME required for bash build script');
    }
    final Directory scriptsDir =
        Directory('$home/$_scriptsRootSuffix');
    await scriptsDir.create(recursive: true);
    final String key =
        '${workingDirectory.hashCode.abs().toRadixString(16)}_'
        '${flutterBin.hashCode.abs().toRadixString(16)}';
    final File script = File('${scriptsDir.path}/build_$key.sh');

    final String pathValue = environment['PATH'] ?? _standardPathTail;
    final StringBuffer body = StringBuffer()
      ..write(
        TerminalScriptHeader.bashPreamble(
          scriptKind: 'iOS Flutter/CocoaPods build wrapper',
        ),
      )
      ..writeln('set -euo pipefail')
      ..writeln('export LANG=en_US.UTF-8')
      ..writeln('export LC_ALL=en_US.UTF-8')
      ..writeln('export COCOAPODS_DISABLE_STATS=true')
      ..writeln('export PATH=${_bashDoubleQuote(pathValue)}');

    for (final String keyName in _scriptExportKeys) {
      if (keyName == 'LANG' || keyName == 'LC_ALL' || keyName == 'COCOAPODS_DISABLE_STATS') {
        continue;
      }
      final String? v = environment[keyName];
      if (v == null || v.isEmpty) continue;
      body.writeln('export $keyName=${_bashDoubleQuote(v)}');
    }

    if (environment['DELETE_FIX_FORCE_IOS_PATHS'] == '1') {
      final String? safe = environment['FLUTTER_APPLICATION_PATH'];
      final String? canonical = environment['DELETE_FIX_CANONICAL_ROOT'];
      if (safe != null && safe.isNotEmpty) {
        body.writeln(
          FlutterIosSpaceSafeBuildLink.bashForcePathsSnippet(
            FlutterIosSpaceSafeBuildSession(
              canonicalRoot: canonical ?? safe,
              safeBuildRoot: safe,
            ),
          ),
        );
      }
    }

    body.writeln('cd ${_bashDoubleQuote(workingDirectory)}');
    if (replaceShellWithExec) {
      body.write('exec ${_bashDoubleQuote(flutterBin)}');
    } else {
      body.write(_bashDoubleQuote(flutterBin));
    }
    for (final String arg in arguments) {
      body.write(' ${_bashDoubleQuote(arg)}');
    }
    body.writeln();
    if (!replaceShellWithExec) {
      body.writeln(r'exit $?');
    }

    await script.writeAsString(body.toString());
    try {
      await Process.run('chmod', <String>['+x', script.path]);
    } catch (_) {}
    return script.path;
  }

  static Map<String, String> _minimalProcessEnvironment(
    Map<String, String> augmented,
  ) {
    final String home =
        augmented['HOME'] ?? Platform.environment['HOME'] ?? '';
    return <String, String>{
      'HOME': home,
      'USER': augmented['USER'] ?? Platform.environment['USER'] ?? '',
      'LANG': 'en_US.UTF-8',
      'LC_ALL': 'en_US.UTF-8',
      'PATH': augmented['PATH'] ?? _standardPathTail,
    };
  }

  /// Same environment map Flutter uses for `pod --version`.
  static Future<String?> _probeLangOnlyPodVersion() async {
    try {
      final ProcessResult ver = await Process.run(
        'pod',
        <String>['--version'],
        environment: <String, String>{'LANG': 'en_US.UTF-8'},
        runInShell: false,
      );
      if (ver.exitCode == 0) {
        final String t = ver.stdout.toString().trim();
        if (t.isNotEmpty) return t;
      }
    } catch (_) {}
    return null;
  }

  /// Symlink Homebrew `pod` into `/usr/local/bin` so Flutter's LANG-only check
  /// can find it without PATH (best-effort; may need admin on some Macs).
  /// Best-effort symlink so Flutter's LANG-only `pod --version` finds Homebrew pod.
  static Future<void> tryInstallPodStandardSymlink(
    String podBin, {
    void Function(String line)? log,
  }) async {
    const String linkPath = '/usr/local/bin/pod';
    try {
      final Link link = Link(linkPath);
      if (await link.exists()) {
        final String target = await link.target();
        if (target == podBin) {
          log?.call('▌ ✓ CocoaPods 표준 경로: `$linkPath`');
          return;
        }
        return;
      }
      final Directory dir = Directory('/usr/local/bin');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      await link.create(podBin);
      log?.call(
        '▌ ✓ CocoaPods symlink (Flutter LANG-only 검사): `$linkPath` → `$podBin`',
      );
    } catch (_) {
      log?.call(
        '▌ ⚠ `/usr/local/bin/pod` symlink 생략 (권한 없음) — bash 래퍼 PATH로 빌드합니다.',
      );
    }
  }

  static Future<String> _resolveWhichExecutable(
    Map<String, String> env,
  ) async {
    const String systemWhich = '/usr/bin/which';
    if (await File(systemWhich).exists()) return systemWhich;
    return 'which';
  }

  static String _bashDoubleQuote(String value) {
    final String escaped = value
        .replaceAll('\\', r'\\')
        .replaceAll('"', r'\"')
        .replaceAll('\$', r'\$')
        .replaceAll('`', r'\`');
    return '"$escaped"';
  }

  static void _ensureStandardPathTail(Map<String, String> env) {
    String current = env['PATH'] ?? '';
    for (final String std in _standardPathTail.split(':')) {
      if (std.isEmpty) continue;
      final List<String> parts = current.split(Platform.pathSeparator);
      if (!parts.contains(std)) {
        current = current.isEmpty
            ? std
            : '$current${Platform.pathSeparator}$std';
      }
    }
    env['PATH'] = current;
  }

  static void _prependPathDir(Map<String, String> env, String dir) {
    if (dir.isEmpty) return;
    String n = dir;
    if (n.endsWith(Platform.pathSeparator)) {
      n = n.substring(0, n.length - 1);
    }
    final String current = env['PATH'] ?? '';
    final List<String> parts = current.split(Platform.pathSeparator);
    if (parts.contains(n)) return;
    env['PATH'] = current.isEmpty ? n : '$n${Platform.pathSeparator}$current';
  }

  static Future<String?> _ensurePodShim(String podBin) async {
    final String? home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    final Directory shims =
        Directory('$home/$_shimsRootSuffix');
    await shims.create(recursive: true);
    final Link link = Link('${shims.path}/pod');
    try {
      if (await link.exists()) {
        final String target = await link.target();
        if (target == podBin) return shims.path;
        await link.delete();
      }
    } on FileSystemException {
      try {
        await link.delete();
      } catch (_) {}
    }
    await link.create(podBin);
    return shims.path;
  }
}

enum CocoaPodsFlutterProbeStatus {
  ok,
  notInstalled,
  brokenInstall,
  unknownVersion,
}

extension on CocoaPodsFlutterProbeStatus {
  String get label => switch (this) {
        CocoaPodsFlutterProbeStatus.ok => 'ok',
        CocoaPodsFlutterProbeStatus.notInstalled => 'which pod 실패',
        CocoaPodsFlutterProbeStatus.brokenInstall => 'pod --version 실패',
        CocoaPodsFlutterProbeStatus.unknownVersion => '버전 형식 인식 불가',
      };
}

class CocoaPodsFlutterProbe {
  const CocoaPodsFlutterProbe({
    required this.flutterWillAccept,
    required this.status,
    this.whichPath,
    this.versionText,
    this.langOnlyVersionFails = false,
  });

  final bool flutterWillAccept;
  final CocoaPodsFlutterProbeStatus status;
  final String? whichPath;
  final String? versionText;

  /// True when `pod --version` with only `LANG` fails (Flutter's real check).
  final bool langOnlyVersionFails;
}

class FlutterIosCocoaPodsPrepareResult {
  const FlutterIosCocoaPodsPrepareResult({
    required this.environment,
    required this.probe,
    required this.usedBashWrapper,
    this.needsBashWrapperForFlutter = false,
  });

  final Map<String, String> environment;
  final CocoaPodsFlutterProbe probe;
  final bool usedBashWrapper;

  /// When true, invoke [FlutterIosCocoaPodsEnv.runViaBashWrapper] for `flutter build`.
  final bool needsBashWrapperForFlutter;

  @Deprecated('Use needsBashWrapperForFlutter')
  bool get needsLoginShellForFlutter => needsBashWrapperForFlutter;
}
