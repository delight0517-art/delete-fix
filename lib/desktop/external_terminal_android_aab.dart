import 'dart:io';

import 'android_compile_sdk_bash_guard.dart';
import 'android_gradle_flavors.dart';
import 'android_terminal_shell.dart';
import 'build_artifact_paths.dart';
import 'models.dart';
import 'project_build_health.dart';
import 'project_display_name.dart';
import 'external_terminal_runner.dart';
import 'terminal_script_header.dart';
import 'silent_log.dart';

/// Builds `flutter build appbundle --release` in **Terminal.app** (RAM-safe).
class ExternalTerminalAndroidAab {
  ExternalTerminalAndroidAab._();

  static String _cacheDir() {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Caches/dev.rogan.deletefix';
  }

  static String _scriptPath(String projectName) =>
      '${_cacheDir()}/term_aab_$projectName.sh';

  static String _sentinelPath(String projectName) =>
      '${_cacheDir()}/term_aab_$projectName.result';

  static String logPathFor(String projectName) =>
      '${_cacheDir()}/term_aab_$projectName.log';

  static String scriptPathFor(String projectName) => _scriptPath(projectName);

  static String execLineFor(String projectName) =>
      "exec bash '${_scriptPath(projectName).replaceAll("'", "'\\''")}'";

  static Future<ExternalTerminalJob?> launch({
    required String projectRoot,
    required String exportAabPath,
    List<String> extraFlutterArgs = const <String>[],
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
    final String pathVars = AndroidTerminalShell.exportAabPathVars(
      projectRoot: projectRoot,
      exportAabPath: exportAabPath,
    );

    final List<String> flavorArgs =
        await AndroidGradleFlavorProbe.flutterBuildAppbundleExtraArgs(
          projectRoot,
        );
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
        '''${TerminalScriptHeader.bashPreamble(scriptKind: '$appTitle · Android App Bundle (Play Store)')}set -euo pipefail
rm -f $sentinelQ
: > $logQ

_df_fail() { echo "failed" > $sentinelQ; }
trap _df_fail ERR

exec > >(_df_tee_ts_pipe $logQ) 2>&1

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "▌ Play Store AAB 빌드 (Terminal) — flutter build appbundle --release"
echo "▌ $flavorKo"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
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

${AndroidCompileSdkBashGuard.preFlutterAppbundleBuildAndRetryBlock(flutterInvoke: 'flutter', extraFlutterArgs: extraArgs)}

${AndroidTerminalShell.flutterAppbundleBuildOutcomeBlock}
${AndroidTerminalShell.findReleaseAabBlock}
${AndroidTerminalShell.rejectStaleAabAfterFailedBuildBlock}

if [ -z "\$AAB" ] || [ ! -f "\$AAB" ]; then
  echo "FAIL: release AAB not found."
  echo "HINT: cd \\\$PROJECT_ROOT && flutter doctor && flutter build appbundle -v"
  exit 1
fi

${AndroidTerminalShell.copyAabToExportBlock()}
AAB_SIZE=\$(stat -f%z "\$EXPORT_AAB" 2>/dev/null || stat -c%s "\$EXPORT_AAB" 2>/dev/null || echo "?")
echo "▌ AAB 검증: size=\$AAB_SIZE bytes path=\$EXPORT_AAB"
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
      '▌ RAM 절약: **Terminal**에서 `flutter build appbundle --release` 실행',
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
        'external_terminal_android_aab',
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
}
