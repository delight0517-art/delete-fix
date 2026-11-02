import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:app_delete_assistant/desktop/ios_install_route_memory.dart';

void main() {
  test('installer failure under errexit releases its device lock', () async {
    final temp = await Directory.systemTemp.createTemp('deletefix-lock-');
    try {
      final helpers = IosInstallRouteMemory.bashHelperSnippet.replaceAll(
        r'${HOME}/Library/Caches/dev.rogan.deletefix/install-locks',
        temp.path,
      );
      final result = await Process.run('/bin/bash', [
        '-c',
        '''
set -e
$helpers
DF_DEVICE_ID=phone
DF_IR_PREFER_IOS_DEPLOY=0
_df_warm_coredevice_tunnel() { :; }
_df_run_devicectl_install_with_stall_guard() { return 1; }
_df_install_ios_deploy_fallback_if_needed() { return 1; }
_df_install_route_execute /fake/App.app
''',
      ]);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(await File('${temp.path}/phone.lock').exists(), isFalse);
    } finally {
      await temp.delete(recursive: true);
    }
  });
}
