import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/ios_entitlement_provisioning_fix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const String sampleLog = '''
Error (Xcode): No Accounts: Add a new account in Accounts settings.
Error (Xcode): Provisioning profile doesn't include the Default Web Browser capability.
Error (Xcode): Entitlement com.apple.developer.web-browser requires approval from Apple
Error (Xcode): Provisioning profile "iOS Team Provisioning Profile: *" doesn't include the App Groups capability.
''';

  test('detects entitlement provisioning mismatch', () {
    expect(
      failureLogLooksLikeIosEntitlementProvisioningMismatch(sampleLog),
      isTrue,
    );
    expect(failureLogLooksLikeIosNoXcodeAccount(sampleLog), isTrue);
    expect(
      failureLogLooksLikeIosDefaultWebBrowserEntitlementBlock(sampleLog),
      isTrue,
    );
    expect(
      failureLogLooksLikeIosAppGroupsProvisioningMismatch(sampleLog),
      isTrue,
    );
    expect(IosEntitlementProvisioningFix.matches(sampleLog), isTrue);
  });

  test('injectTeamOnAllBundleTargets adds team on extension configs', () {
    const String pbx = '''
\t\tbuildSettings = {
\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.example.app.share;
\t\t\tCODE_SIGN_STYLE = Manual;
\t\t};
''';
    final String out =
        IosEntitlementProvisioningFix.injectTeamOnAllBundleTargetsForTest(
          pbx,
          developmentTeam: 'A1B2C3D4E5',
        );
    expect(out, contains('DEVELOPMENT_TEAM = A1B2C3D4E5'));
    expect(out, contains('CODE_SIGN_STYLE = Automatic'));
  });

  test('python autofix source is wired', () {
    expect(
      IosEntitlementProvisioningFix.pythonAutofixSource,
      contains('entitlementprov-autofix'),
    );
  });

  const String plaLog = '''
/RiseSync.xcodeproj: error: Unable to process request - PLA Update available: You currently don't have access to this membership resource. To resolve this issue, agree to the latest Program License Agreement in your developer account.
/RiseSync.xcodeproj: error: Provisioning profile "iOS Team Provisioning Profile: com.rogan.risesync" doesn't include the HomeKit capability.
/RiseSync.xcodeproj: error: Provisioning profile "iOS Team Provisioning Profile: com.rogan.risesync" doesn't include the Time Sensitive Notifications capability.
/RiseSync.xcodeproj: error: Provisioning profile "iOS Team Provisioning Profile: com.rogan.risesync" doesn't include the com.apple.developer.homekit and com.apple.developer.usernotifications.time-sensitive entitlements.
** BUILD FAILED **
''';

  test('detects PLA update required', () {
    expect(failureLogLooksLikePlaUpdateRequired(plaLog), isTrue);
  });

  test('detects HomeKit provisioning mismatch', () {
    expect(failureLogLooksLikeHomeKitProvisioningMismatch(plaLog), isTrue);
  });

  test('detects TimeSensitive provisioning mismatch', () {
    expect(
      failureLogLooksLikeTimeSensitiveProvisioningMismatch(plaLog),
      isTrue,
    );
  });

  test('umbrella matcher catches PLA+HomeKit+TimeSensitive log', () {
    expect(
      failureLogLooksLikeIosEntitlementProvisioningMismatch(plaLog),
      isTrue,
    );
    expect(IosEntitlementProvisioningFix.matches(plaLog), isTrue);
  });

  test('python autofix source detects PLA and HomeKit patterns', () {
    final String src = IosEntitlementProvisioningFix.pythonAutofixSource;
    expect(src, contains('PLA Update available'));
    expect(src, contains("doesn't include the HomeKit capability"));
    expect(
      src,
      contains("doesn't include the Time Sensitive Notifications capability"),
    );
    expect(src, contains('PLA_BLOCKED_KEYS'));
    expect(src, contains('strip_pla_blocked_keys'));
    expect(src, contains('ALARMKIT_KEY'));
  });

  const String alarmLog = '''
Error (Xcode): Entitlement com.apple.developer.alarmkit not found and this is not a valid entitlement.
''';

  test('detects AlarmKit entitlement mismatch', () {
    expect(failureLogLooksLikeAlarmKitEntitlementMismatch(alarmLog), isTrue);
    expect(
      failureLogLooksLikeIosEntitlementProvisioningMismatch(alarmLog),
      isTrue,
    );
  });

  test('AlarmKit Swift module import is not entitlement mismatch', () {
    const String compileLog = '''
-module-can-import-version AlarmKit 2303.5.3 1.0.0
** BUILD FAILED **
''';
    expect(failureLogLooksLikeAlarmKitEntitlementMismatch(compileLog), isFalse);
    expect(
      failureLogLooksLikeIosEntitlementProvisioningMismatch(compileLog),
      isFalse,
    );
  });
}
