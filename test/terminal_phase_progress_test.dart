import 'package:app_delete_assistant/desktop/terminal_phase_progress.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tryParseLine reads progress percent lines', () {
    final TerminalPhaseProgressSnapshot? snap =
        TerminalPhaseProgress.tryParseLine(
      '▌ Delete Fix · 진행 42% · 약 58% 남음 · iPhone 설치 중 · 30s/180s · devicectl',
    );
    expect(snap, isNotNull);
    expect(snap!.donePercent, 42);
    expect(snap.remainingPercent, 58);
    expect(snap.label, contains('iPhone 설치'));
  });

  test('tryParseLine strips leading Terminal timestamp prefix', () {
    final TerminalPhaseProgressSnapshot? snap =
        TerminalPhaseProgress.tryParseLine(
      '[22:49:03 +0m31s] ▌ Delete Fix · 진행 42% · 약 58% 남음 · iPhone 설치 중',
    );
    expect(snap?.donePercent, 42);
  });

  test('bash helper block passes bash -n', () async {
    final String block = TerminalPhaseProgress.bashHelperBlock();
    expect(block, contains(r'_max="${_max:-1}"'));
  });

  test('integrityIssue and runtime ensure block', () {
    expect(
      TerminalPhaseProgress.integrityIssue('_df_progress_emit 1 "x"'),
      isNotNull,
    );
    expect(
      TerminalPhaseProgress.integrityIssue(
        '${TerminalPhaseProgress.bashHelperBlock()}\n_df_progress_emit 1 "x"',
      ),
      isNull,
    );
    final String runtime = TerminalPhaseProgress.bashRuntimeEnsureBlock();
    expect(runtime, contains('declare -F _df_progress_emit'));
    expect(runtime, contains('DELETEFIX_PROGRESS_HELPERS'));
  });
}
