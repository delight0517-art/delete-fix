import 'dart:io';

import 'android_compile_sdk_bash_guard.dart';
import 'android_device_install_sop.dart';
import 'android_gradle_flavors.dart';
import 'android_terminal_shell.dart';
import 'build_artifact_paths.dart';
import 'models.dart';
import 'project_build_health.dart';
import 'project_display_name.dart';
import 'external_terminal_runner.dart';
import 'terminal_script_header.dart';
import 'silent_log.dart';

/// Builds `flutter build apk --release` in **Terminal.app** so Gradle does not
/// jetsam-kill Delete Fix when RAM is low.
class ExternalTerminalAndroidApk {
  ExternalTerminalAndroidApk._();

  static String _cacheDir() {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Caches/dev.rogan.deletefix';
  }

  static String _scriptPath(String projectName) =>
      '${_cacheDir()}/term_apk_$projectName.sh';

  static String _sentinelPath(String projectName) =>
      '${_cacheDir()}/term_apk_$projectName.result';

  static String logPathFor(String projectName) =>
      '${_cacheDir()}/term_apk_$projectName.log';

  static String scriptPathFor(String projectName) => _scriptPath(projectName);

  /// One-liner Terminal uses (for clipboard).
  static String execLineFor(String projectName) =>
      "exec bash '${_scriptPath(projectName).replaceAll("'", "'\\''")}'";

  static Future<ExternalTerminalJob?> launch({
    required String projectRoot,
    required String exportApkPath,
    List<String> extraFlutterArgs = const <String>[],
    String? adbSerial,
    String? applicationId,
    String? deviceNameHint,
    bool installToConnectedDevice = false,
    bool alsoExportKakao = true,
    void Function(String line)? log,
  }) async {
    final String projectName = BuildArtifactPaths.androidExportFileStem(
      projectRoot,
    );
    final String appTitle = await ProjectDisplayName.resolveForAndroid(
      projectRoot,
    );
    final Directory cacheDir = Directory(_cacheDir());
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }

    final String scriptPath = _scriptPath(projectName);
    final String sentinelPath = _sentinelPath(projectName);
    final String logPath = logPathFor(projectName);
    final String sentinelQ = _shellEscape(sentinelPath);
    final String logQ = _shellEscape(logPath);
    final String pathVars = AndroidTerminalShell.exportPathVars(
      projectRoot: projectRoot,
      exportApkPath: exportApkPath,
      adbSerial: adbSerial,
      applicationId: applicationId,
    );

    final List<String> flavorArgs =
        await AndroidGradleFlavorProbe.flutterBuildApkExtraArgs(projectRoot);
    final List<String> mergedFlutterArgs = <String>[
      ...flavorArgs,
      ...extraFlutterArgs,
    ];
    final String extraArgs = mergedFlutterArgs.isEmpty
        ? ''
        : ' ${mergedFlutterArgs.map(_shellEscape).join(' ')}';
    final List<String> flavorNames =
        await AndroidGradleFlavorProbe.listProductFlavors(projectRoot);
    final String flavorKo = AndroidGradleFlavorProbe.koFlavorHint(
      flavorNames,
      flavorArgs,
    );

    final String kindKo = installToConnectedDevice
        ? '$appTitle · Android APK build + flutter install'
        : '$appTitle · Android APK (Terminal)';

    await ProjectBuildPreflight.applyBeforeTerminal(
      project: FlutterProject(
        packageName: projectName,
        rootPath: projectRoot,
        iosBundleIds: const <String>[],
        macosBundleIds: const <String>[],
        recentMacAppPath: null,
        lastModified: DateTime.now(),
      ),
      log: log,
    );

    final String script =
        '''${TerminalScriptHeader.bashPreamble(scriptKind: kindKo)}set -euo pipefail
rm -f $sentinelQ
: > $logQ

_df_fail() { echo "failed" > $sentinelQ; }
trap _df_fail ERR

exec > >(_df_tee_ts_pipe $logQ) 2>&1

echo ">> Android APK build (Terminal) — outside Delete Fix app"
echo ">> ${_shellEscape(flavorKo)}"
$pathVars

cd "\$PROJECT_ROOT"

if ! command -v flutter >/dev/null 2>&1; then
  echo "FAIL: flutter not on PATH"
  exit 1
fi

if [ ! -d android ]; then
  echo "FAIL: android/ folder missing"
  exit 1
fi

${installToConnectedDevice ? AndroidDeviceInstallSop.terminalPreambleBlock(deviceNameHint: deviceNameHint, projectSlug: projectName) + '\n\n' : ''}${AndroidCompileSdkBashGuard.preFlutterBuildAndRetryBlock(flutterInvoke: 'flutter', extraFlutterArgs: extraArgs)}

${AndroidTerminalShell.flutterApkBuildOutcomeBlock}
${AndroidTerminalShell.findReleaseApkBlock}
${AndroidTerminalShell.rejectStaleApkAfterFailedBuildBlock}

if [ -z "\$APK" ] || [ ! -f "\$APK" ]; then
  echo "FAIL: release APK not found."
  echo "HINT: cd \\\$PROJECT_ROOT && flutter doctor && flutter build apk -v"
  exit 1
fi

${installToConnectedDevice ? AndroidDeviceInstallSop.installBlock() : ''}
${_tailAfterApkFound(installToConnectedDevice: installToConnectedDevice, alsoExportKakao: alsoExportKakao)}
echo "success" > $sentinelQ
trap - ERR
''';

    final File sentinel = File(sentinelPath);
    if (await sentinel.exists()) await sentinel.delete();
    final File logFile = File(logPath);
    if (await logFile.exists()) await logFile.delete();

    await File(scriptPath).writeAsString(script);
    await Process.run('chmod', <String>['+x', scriptPath]);

    log?.call(
      installToConnectedDevice
          ? '▌ **Terminal SOP**: devices → idle(90s cap) → build → **adb guaranteed install**'
          : '▌ RAM 절약: **Terminal**에서 `flutter build apk` 실행',
    );
    log?.call('▌ 스크립트: $scriptPath');
    log?.call('▌ 로그: $logPath');

    final ProcessResult openResult = await Process.run('osascript', <String>[
      '-e',
      'tell application "Terminal"\n'
          '  do script "exec bash ${_shellEscape(scriptPath)}"\n'
          '  activate\n'
          'end tell',
    ]);

    if (openResult.exitCode != 0) {
      await SilentLog.info(
        'external_terminal_android_apk',
        'open_failed err=${openResult.stderr}',
      );
      return null;
    }

    return ExternalTerminalJob(
      projectName: projectName,
      scriptPath: scriptPath,
      sentinelPath: sentinelPath,
      logPath: logPath,
    );
  }

  static String _shellEscape(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";

  static String _tailAfterApkFound({
    required bool installToConnectedDevice,
    required bool alsoExportKakao,
  }) {
    if (alsoExportKakao) {
      return AndroidTerminalShell.copyApkToExportBlock();
    }
    if (!installToConnectedDevice) {
      return r'echo "OK: APK at $APK"';
    }
    return '';
  }
}
