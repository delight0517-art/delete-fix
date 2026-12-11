import 'dart:io';

import 'package:app_delete_assistant/desktop/self_heal_remedy_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('postconditionMet for native assets when framework exists', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_ledger_');
    final Directory na = Directory(
      '${tmp.path}/build/native_assets/ios/objective_c.framework',
    );
    await na.create(recursive: true);
    expect(
      await SelfHealRemedyLedger.postconditionMet(
        remedyId: SelfHealRemedyLedger.remedyNativeAssetsDeepClean,
        projectRoot: tmp.path,
      ),
      isTrue,
    );
    expect(
      await SelfHealRemedyLedger.shouldSkipJobRemediation(
        remedyId: SelfHealRemedyLedger.remedyNativeAssetsDeepClean,
        projectRoot: tmp.path,
        logText: 'some unrelated log',
      ),
      isTrue,
    );
  });

  test('invalidates ledger when failure recurs in log', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_ledger2_');
    final Directory na = Directory(
      '${tmp.path}/build/native_assets/ios/objective_c.framework',
    );
    await na.create(recursive: true);
    await SelfHealRemedyLedger.recordApplied(
      remedyId: SelfHealRemedyLedger.remedyNativeAssetsDeepClean,
      projectRoot: tmp.path,
    );
    const String failLog =
        'NativeAssetsManifest.json references objective_c, which was not found '
        'in /tmp/build/native_assets/ios/.';
    expect(
      await SelfHealRemedyLedger.shouldSkipJobRemediation(
        remedyId: SelfHealRemedyLedger.remedyNativeAssetsDeepClean,
        projectRoot: tmp.path,
        logText: failLog,
      ),
      isFalse,
    );
  });

  test('bash ledger block passes bash -n', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_ledger_sh_');
    final File script = File('${tmp.path}/ledger.sh');
    await script.writeAsString('''#!/bin/bash
${SelfHealRemedyLedger.bashLedgerBlock()}
_df_ledger_mark ios_native_assets_deep_clean
''');
    final ProcessResult r = await Process.run('bash', <String>['-n', script.path]);
    expect(r.exitCode, 0, reason: r.stderr.toString());
  });
}
