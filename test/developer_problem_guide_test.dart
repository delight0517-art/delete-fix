import 'dart:io';

import 'package:app_delete_assistant/desktop/developer_problem_guide.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/ios_entitlement_provisioning_fix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('classifies No Accounts as manual Xcode step', () {
    const String log = 'Error (Xcode): No Accounts: Add a new account in Accounts settings.';
    final report = DeveloperProblemGuide.classify(logText: log);
    expect(report, isNotNull);
    expect(report!.isCodeBug, isFalse);
    expect(report.manualSteps, isNotEmpty);
  });

  test('proactive strip removes alarmkit from temp entitlements file', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_alarmkit_');
    final Directory appDir = Directory('${tmp.path}/RiseSync/Resources');
    await appDir.create(recursive: true);
    final File ent = File('${appDir.path}/RiseSync.entitlements');
    await ent.writeAsString('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.developer.alarmkit</key><true/>
</dict></plist>
''');
    final int n = await IosEntitlementProvisioningFix.proactiveStripDevBlockers(
      projectRoot: tmp.path,
      log: (_) {},
    );
    expect(n, 1);
    final String after = await ent.readAsString();
    expect(after.contains('com.apple.developer.alarmkit'), isFalse);
    await tmp.delete(recursive: true);
  });
}
