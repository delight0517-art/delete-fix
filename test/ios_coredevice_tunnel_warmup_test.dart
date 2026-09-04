import 'dart:io';

import 'package:app_delete_assistant/desktop/ios_coredevice_tunnel_warmup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bash helper snippet passes bash -n', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_cdev_');
    final File script = File('${tmp.path}/coredevice_helpers.sh');
    await script.writeAsString('''#!/bin/bash
set -uo pipefail
${IosCoredeviceTunnelWarmup.bashHelperSnippet}
echo ok
''');
    final ProcessResult r = await Process.run('bash', <String>['-n', script.path]);
    expect(r.exitCode, 0, reason: r.stderr.toString());
    expect(
      IosCoredeviceTunnelWarmup.bashHelperSnippet,
      isNot(contains(r'_elapsed=\$((_elapsed')),
    );
  });

  test('bash snippets are wired', () {
    expect(
      IosCoredeviceTunnelWarmup.bashHelperSnippet,
      contains('_df_try_ios_deploy_install'),
    );
    expect(
      IosCoredeviceTunnelWarmup.bashHelperSnippet,
      contains('_df_install_ios_deploy_fallback_if_needed'),
    );
    expect(
      IosCoredeviceTunnelWarmup.bashHelperSnippet,
      contains('_df_devicectl_launch_bounded'),
    );
    expect(
      IosCoredeviceTunnelWarmup.bashHelperSnippet,
      contains('_df_run_with_timeout'),
    );
    expect(
      IosCoredeviceTunnelWarmup.bashHelperSnippet,
      contains('터널 이미 connected'),
    );
    expect(
      IosCoredeviceTunnelWarmup.bashInstallFailureReportSnippet,
      contains('deletefix_report_install_device_not_found'),
    );
    expect(
      IosCoredeviceTunnelWarmup.bashInstallFailureReportSnippet,
      contains('deletefix_log_install_succeeded'),
    );
    expect(
      IosCoredeviceTunnelWarmup.bashInstallFailureReportSnippet,
      contains('InstallComplete'),
    );
    expect(
      IosCoredeviceTunnelWarmup.bashHelperSnippet,
      contains('>/dev/null 2>/dev/null'),
    );
    expect(
      IosCoredeviceTunnelWarmup.bashHelperSnippet,
      contains('_df_sanitize_ios_hardware_udid'),
    );
    expect(IosCoredeviceTunnelWarmup.koreanGuidanceLines, isNotEmpty);
  });
}
