import 'package:app_delete_assistant/desktop/generated_terminal_script_validator.dart';
import 'package:app_delete_assistant/desktop/terminal_build_watchdog.dart';
import 'package:app_delete_assistant/desktop/terminal_phase_progress.dart';
import 'package:app_delete_assistant/desktop/terminal_script_header.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('integrityIssue flags calls without definition', () {
    const String stale = r'''
_df_run_devicectl_install_with_stall_guard() {
  _df_progress_emit 82 "iPhone 설치 시작" "devicectl"
}
''';
    expect(TerminalPhaseProgress.integrityIssue(stale), isNotNull);
    expect(
      GeneratedTerminalScriptValidator.integrityIssue(stale),
      contains('_df_progress_emit'),
    );
  });

  test('healBeforeTerminalWrite injects progress helpers', () {
    const String stale = r'''
_df_run_devicectl_install_with_stall_guard() {
  _df_progress_emit 82 "iPhone 설치 시작" "devicectl"
}
''';
    final String healed =
        GeneratedTerminalScriptValidator.healBeforeTerminalWrite(stale);
    expect(healed, contains('_df_progress_emit()'));
    expect(TerminalPhaseProgress.integrityIssue(healed), isNull);
  });

  test('bash preamble includes runtime progress ensure', () {
    final String preamble = TerminalScriptHeader.bashPreamble(
      scriptKind: 'test',
    );
    expect(preamble, contains('runtime self-heal: missing _df_progress_emit'));
    expect(preamble, contains('DELETEFIX_PROGRESS_HELPERS'));
  });

  test('sanitize and validator agree on stale native install scripts', () {
    const String stale = r'''
echo "BUILD SUCCEEDED"
_df_install_route_execute "$APP"
_df_run_devicectl_install_with_stall_guard() {
  _df_progress_emit 82 "iPhone 설치 시작" "devicectl"
}
''';
    final String fixed = TerminalBuildWatchdog.sanitizeKnownShellMistakes(stale);
    expect(GeneratedTerminalScriptValidator.integrityIssue(fixed), isNull);
  });
}
