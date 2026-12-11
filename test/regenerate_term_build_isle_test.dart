import 'dart:io';

import 'package:app_delete_assistant/desktop/external_terminal_install_queue.dart';
import 'package:app_delete_assistant/desktop/external_terminal_runner.dart';
import 'package:app_delete_assistant/desktop/ios_terminal_build_orchestrator.dart';
import 'package:app_delete_assistant/desktop/terminal_autofix_wrapper.dart';
import 'package:app_delete_assistant/desktop/terminal_build_watchdog.dart';
import 'package:app_delete_assistant/desktop/terminal_script_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Regenerates `term_build_isle.sh` in the Delete Fix cache for smoke checks.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('regenerate isle term_build script and pass bash -n', () async {
    const String projectRoot =
        '/Users/test-user/Desktop/appDev/library-content-sns/11-1Isle/isle';
    const String dev = 'FF688590-6923-5264-8C92-DEA3F99775A5';
    const String bundle = 'com.isle.app.isle.dev';

    final IosTerminalBuildBundle bundleBody =
        await IosTerminalBuildOrchestrator.prepare(
      projectRoot: projectRoot,
      coreDeviceUuid: dev,
      bundleIdentifier: bundle,
      deviceNameHint: "Rogan's iPhone",
      lightweightDartPrep: true,
    );

    final String scriptPath =
        ExternalTerminalRunner.logPathFor('isle').replaceAll('.log', '.sh');
    final String logPath = ExternalTerminalRunner.logPathFor('isle');
    final String sentinelPath =
        '${File(scriptPath).parent.path}/term_build_isle.result';

    final String script = TerminalBuildWatchdog.sanitizeKnownShellMistakes(
      TerminalAutofixWrapper.compose(
        preamble: TerminalScriptHeader.bashPreamble(
          scriptKind: 'iPhone build & install (external Terminal)',
        ),
        setOptions: 'set -uo pipefail',
        body: bundleBody.bashBody.trimRight(),
        projectRoot: projectRoot,
        logPath: logPath,
        scriptKindKo: 'iPhone 빌드·설치 (external Terminal)',
        bodyRunsWithSetE: true,
        sentinelPath: sentinelPath,
        successKoMessage: '빌드·설치가 완료됐어요.',
      ),
    );

    await File(scriptPath).writeAsString(script);
    await Process.run('chmod', <String>['+x', scriptPath]);

    expect(script, contains('_df_progress_emit'));
    expect(script, contains('df_run_with_build_watchdog'));
    expect(script, contains('_df_preserve_backup_maybe'));
    expect(script, contains('_df_run_install_with_progress'));

    final ProcessResult syntax =
        await Process.run('bash', <String>['-n', scriptPath]);
    expect(
      syntax.exitCode,
      0,
      reason: 'bash -n failed:\n${syntax.stderr}',
    );
  });
}
