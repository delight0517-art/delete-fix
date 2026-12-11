import 'package:app_delete_assistant/desktop/terminal_script_header.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bashPreamble includes shebang, app label, and echo line', () {
    final String head = TerminalScriptHeader.bashPreamble(
      scriptKind: 'Test script',
    );
    expect(head, startsWith('#!/bin/bash'));
    expect(head, contains('Delete Fix'));
    expect(head, contains('Script: Test script'));
    expect(head, contains('_df_ts_prefix) ▶'));
    expect(head, contains(r"printf '\033]0;%s\007'"));
    expect(head, contains('Delete Fix · Test script'));
    expect(head, contains('build ?'));
  });

  test('commentLines are hash-prefixed', () {
    final List<String> lines = TerminalScriptHeader.commentLines(
      scriptKind: 'Recipe',
    );
    expect(lines.every((String l) => l.startsWith('#')), isTrue);
    expect(lines.first, contains('Delete Fix'));
  });
}
