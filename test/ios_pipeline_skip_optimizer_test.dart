import 'dart:io';

import 'package:app_delete_assistant/desktop/ios_pipeline_skip_optimizer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'df_preserve_app_data_across_reinstall_v1': false,
    });
  });

  test('bash embed includes skip report and PO flags', () async {
    final String embed = await IosPipelineSkipOptimizer.bashEmbedBlock(
      projectRoot: '/tmp/RiseSync',
      bundleId: 'com.rogan.risesync',
      deviceId: 'FF688590-6923-5264-8C92-DEA3F99775A5',
      nativeOnly: true,
    );
    expect(embed, contains('ios_pipeline_skip_optimizer'));
    expect(embed, contains('_df_pipeline_skip_report'));
    expect(embed, contains('PO_SKIP_PRESERVE'));
    expect(embed, contains('PO_SKIP_NATIVE_BUILD'));
    expect(embed, contains('PO_SKIP_FLUTTER_BUILD'));
    expect(embed, contains('DF_FP_SKIP_PEER_XCODE'));

    final Directory tmp = await Directory.systemTemp.createTemp('df_po_');
    final File script = File('${tmp.path}/po.sh');
    await script.writeAsString('''#!/bin/bash
set -uo pipefail
$embed
''');
    final ProcessResult r =
        await Process.run('bash', <String>['-n', script.path]);
    expect(r.exitCode, 0, reason: r.stderr.toString());
  });

  test('formatPlanLinesKo on first build', () async {
    final List<String> lines = await IosPipelineSkipOptimizer.formatPlanLinesKo(
      projectRoot: '/tmp/new_project',
      bundleId: 'com.test.app',
      deviceId: 'dev-1',
    );
    expect(lines.first, contains('pipeline skip'));
  });

  test('analyze marks preserve backup skip by default', () async {
    final PipelineSkipPlan plan = await IosPipelineSkipOptimizer.analyze(
      projectRoot: '/tmp/p',
      bundleId: 'com.test',
      deviceId: 'dev',
      nativeOnly: true,
    );
    final item = plan.items.firstWhere((PipelineSkipItem i) => i.id == 'preserve_backup');
    expect(item.skip, isTrue);
  });
}
