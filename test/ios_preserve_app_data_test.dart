import 'dart:io';

import 'package:app_delete_assistant/desktop/ios_preserve_app_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('preserve helper block passes bash -n', () async {
    final String block = IosPreserveAppData.helperFunctions(
      qDev: r'"$DF_DEVICE_ID"',
      qBundle: r'"${DF_TARGET_BUNDLE:-}"',
    );
    expect(block, contains('_df_preserve_backup_maybe'));
    expect(block, contains('DELETEFIX_SKIP_PRESERVE_ON_UPGRADE'));
    expect(block, contains('_df_preserve_run_bounded'));
    expect(block, contains('업그레이드 · 백업 생략'));

    final Directory tmp = await Directory.systemTemp.createTemp('df_preserve_');
    final File script = File('${tmp.path}/preserve_helpers.sh');
    await script.writeAsString('''#!/bin/bash
set -uo pipefail
DF_DEVICE_ID=FF688590-6923-5264-8C92-DEA3F99775A5
DF_TARGET_BUNDLE=com.example.app
$block
echo ok
''');
    final ProcessResult r = await Process.run('bash', <String>['-n', script.path]);
    expect(r.exitCode, 0, reason: r.stderr.toString());
  });
}
