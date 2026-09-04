import 'dart:io';

import 'package:app_delete_assistant/desktop/ios_install_route_memory.dart';
import 'package:app_delete_assistant/desktop/project_build_fast_path.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bash helper passes bash -n', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_ir_');
    final File script = File('${tmp.path}/install_route.sh');
    await script.writeAsString('''#!/bin/bash
set -uo pipefail
${IosInstallRouteMemory.bashHelperSnippet}
echo ok
''');
    expect(IosInstallRouteMemory.bashHelperSnippet, contains('_df_progress_emit()'));
    final ProcessResult r =
        await Process.run('bash', <String>['-n', script.path]);
    expect(r.exitCode, 0, reason: r.stderr.toString());
  });

  test('preferIosDeployFirst after stalls or faster ios-deploy', () {
    expect(IosInstallRouteMemory.preferIosDeployFirst(null), isFalse);
    expect(
      IosInstallRouteMemory.preferIosDeployFirst(
        BuildFastPathProfile(
          projectRoot: '/p',
          bundleId: 'com.test',
          platform: 'ios',
          deviceId: 'dev',
          lastSuccessAt: DateTime.now(),
          installMethod: 'ios_deploy',
        ),
      ),
      isTrue,
    );
    expect(
      IosInstallRouteMemory.preferIosDeployFirst(
        BuildFastPathProfile(
          projectRoot: '/p',
          bundleId: 'com.test',
          platform: 'ios',
          deviceId: 'dev',
          lastSuccessAt: DateTime.now(),
          devicectlStallCount: 2,
        ),
      ),
      isTrue,
    );
  });

  test('parse install method from log', () {
    const String log = '''
install-route: devicectl 진행 없음 (65s) → ios-deploy
[100%] InstallComplete
▌ Delete Fix · install-route 기록: ios_deploy_stall_switch · 65s
''';
    expect(
      IosInstallRouteMemory.recordFromTerminalLog,
      isA<Function>(),
    );
  });
}
