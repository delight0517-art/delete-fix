import 'dart:convert';
import 'dart:io';

import 'build_route_memory.dart';
import 'external_terminal_runner.dart';
import 'silent_log.dart';
import 'terminal_script_header.dart';

/// Opens Terminal.app with `cd <root> && npm run dev` (or custom command).
///
/// The dev server usually runs until the user stops it; Delete Fix treats
/// **Terminal launch** as success and does not wait for npm to exit.
class ExternalTerminalWebsiteRunner {
  ExternalTerminalWebsiteRunner._();

  static const BuildRoutePlan _routePlan = BuildRoutePlan(
    primary: BuildRouteCandidate(
      id: BuildRouteId.projectInstallScript,
      labelKo: 'Website dev server (Terminal)',
      terminalCapable: true,
    ),
    fallbacks: <BuildRouteCandidate>[],
  );

  static String _cacheDir() {
    final String home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/Library/Caches/dev.rogan.deletefix';
  }

  static String _slug(String projectRoot) {
    final String name = projectRoot
        .replaceAll('\\', '/')
        .split('/')
        .where((String s) => s.isNotEmpty)
        .last;
    return name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  static String _scriptPath(String slug) => '${_cacheDir()}/term_web_$slug.sh';

  static String _sentinelPath(String slug) =>
      '${_cacheDir()}/term_web_$slug.result';

  static String logPathFor(String slug) => '${_cacheDir()}/term_web_$slug.log';

  static String _shellEscape(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";

  static Future<ExternalTerminalJob?> launch({
    required String projectRoot,
    required String devCommand,
    void Function(String line)? log,
  }) async {
    final String slug = _slug(projectRoot);
    final String scriptPath = _scriptPath(slug);
    final String sentinelPath = _sentinelPath(slug);
    final String logPath = logPathFor(slug);
    final String metaPath = '${_cacheDir()}/term_web_$slug.meta.json';
    final String rootQ = _shellEscape(projectRoot);
    final String sentinelQ = _shellEscape(sentinelPath);
    final String logQ = _shellEscape(logPath);

    final String script = '''${TerminalScriptHeader.bashPreamble(
      scriptKind: 'Website dev server (external Terminal)',
      extraComment: devCommand,
    )}set -euo pipefail

rm -f $sentinelQ
: > $logQ

_df_fail() {
  echo "failed" > $sentinelQ
}
trap _df_fail ERR

exec > >(_df_tee_ts_pipe $logQ) 2>&1

cd $rootQ
echo "started" > $sentinelQ
echo "▌ $devCommand (Delete Fix — 서버가 켜진 채로 유지됩니다)"
$devCommand
echo "stopped" > $sentinelQ
trap - ERR
''';

    final File sentinel = File(sentinelPath);
    if (await sentinel.exists()) await sentinel.delete();
    final File logFile = File(logPath);
    if (await logFile.exists()) await logFile.delete();

    await File(scriptPath).writeAsString(script);
    await File(metaPath).writeAsString(
      '{"route":"website","devCommand":${jsonEncode(devCommand)}}\n',
    );
    await Process.run('chmod', <String>['+x', scriptPath]);

    log?.call('▌ Website dev — Terminal 창을 엽니다.');
    log?.call('▌ cd $projectRoot');
    log?.call('▌ $devCommand');

    final ProcessResult openResult = await Process.run(
      'osascript',
      <String>[
        '-e',
        'tell application "Terminal"\n'
            '  do script "exec bash ${_shellEscape(scriptPath)}"\n'
            '  activate\n'
            'end tell',
      ],
    );

    if (openResult.exitCode != 0) {
      await SilentLog.info(
        'external_terminal_website',
        'open_failed err=${openResult.stderr}',
      );
      return null;
    }

    await SilentLog.info(
      'external_terminal_website',
      'launched root=$projectRoot cmd=$devCommand',
    );

    return ExternalTerminalJob(
      projectName: slug,
      scriptPath: scriptPath,
      sentinelPath: sentinelPath,
      logPath: logPath,
      metaPath: metaPath,
      routePlan: _routePlan,
      buildRouteId: BuildRouteId.projectInstallScript,
      startedAt: DateTime.now(),
    );
  }
}
