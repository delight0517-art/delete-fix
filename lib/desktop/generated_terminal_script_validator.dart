import 'dart:io';

import 'terminal_build_watchdog.dart';
import 'terminal_phase_progress.dart';

/// Write-time checks for Delete Fix generated Terminal `.sh` artifacts.
///
/// `bash -n` catches syntax only — helpers like `_df_progress_emit` can be
/// missing while the script still parses. This hub heals + reports that class.
abstract final class GeneratedTerminalScriptValidator {
  GeneratedTerminalScriptValidator._();

  /// Non-null when embeddable bash helpers are called but not defined.
  static String? integrityIssue(String script) =>
      TerminalPhaseProgress.integrityIssue(script);

  /// Sanitize known stale patterns (wait glue, progress emit, preserve copy, …).
  static String healBeforeTerminalWrite(String script) {
    var out = TerminalBuildWatchdog.sanitizeKnownShellMistakes(script);
    if (integrityIssue(out) != null) {
      out = TerminalBuildWatchdog.sanitizeKnownShellMistakes(out);
    }
    return out;
  }

  static Future<bool> passesBashSyntaxCheck(String scriptPath) async {
    final ProcessResult syntax = await Process.run(
      'bash',
      <String>['-n', scriptPath],
    );
    return syntax.exitCode == 0;
  }

  /// Human-readable issue list for diagnostic scripts / job logs.
  static List<String> describeIssues(String script) {
    final List<String> out = <String>[];
    final String? progress = integrityIssue(script);
    if (progress != null) out.add(progress);
    return out;
  }
}
