import 'dart:io';

import 'package:app_delete_assistant/desktop/terminal_log_timestamps.dart';
import 'package:app_delete_assistant/desktop/terminal_script_header.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bash timestamp block passes bash -n', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_ts_');
    final File script = File('${tmp.path}/ts_helpers.sh');
    await script.writeAsString('''#!/bin/bash
set -uo pipefail
${TerminalLogTimestamps.bashBlock}
_df_echo_ts "ok"
''');
    final ProcessResult r =
        await Process.run('bash', <String>['-n', script.path]);
    expect(r.exitCode, 0, reason: r.stderr.toString());
  });

  test('bashPreamble embeds timestamp helpers and tee pipe', () {
    final String head = TerminalScriptHeader.bashPreamble(
      scriptKind: 'Test script',
    );
    expect(head, contains('_df_tee_ts_pipe'));
    expect(head, contains('_df_ts_prefix'));
    expect(head, contains('DELETEFIX_START_EPOCH'));
  });

  test('stripLeadingPrefix removes wall clock + elapsed tag', () {
    const String raw =
        '[22:48:32 +2m15s] ▌ Delete Fix · CoreDevice 터널 워밍업';
    expect(
      TerminalLogTimestamps.stripLeadingPrefix(raw),
      '▌ Delete Fix · CoreDevice 터널 워밍업',
    );
    expect(
      TerminalLogTimestamps.stripLeadingPrefix('no prefix line'),
      'no prefix line',
    );
  });
}
