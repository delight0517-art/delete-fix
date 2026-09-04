import 'dart:io';

import 'package:app_delete_assistant/desktop/apple_build_platform_probe.dart';
import 'package:app_delete_assistant/desktop/apple_signing_requirements.dart';
import 'package:app_delete_assistant/desktop/apple_xcodebuild_policy.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/native_apple_build.dart';
import 'package:app_delete_assistant/desktop/native_terminal_build_destination.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('signing probe detects network extension entitlements', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_sign_');
    final File ent = File('${tmp.path}/VeilDNSProxy/VeilDNSProxy.entitlements');
    await ent.create(recursive: true);
    await ent.writeAsString('''
<dict>
  <key>com.apple.developer.networking.networkextension</key>
  <array>
    <string>dns-proxy</string>
  </array>
</dict>
''');
    final AppleSigningRequirementsReport r =
        await AppleSigningRequirementsProbe.probe(tmp.path);
    expect(r.blocksAdHocSigning, isTrue);
    await tmp.delete(recursive: true);
  });

  test('platform probe prefers iOS when only iphoneos SDK', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_plat_');
    final File pbx = File('${tmp.path}/App.xcodeproj/project.pbxproj');
    await pbx.create(recursive: true);
    await pbx.writeAsString('SDKROOT = iphoneos;\nSUPPORTED_PLATFORMS = iphoneos;');
    final AppleBuildPlatformReport r = await AppleBuildPlatformProbe.probe(
      projectRoot: tmp.path,
    );
    expect(r.primary, ApplePrimaryPlatform.ios);
    expect(r.macDestinationLikelyWrong, isTrue);
    await tmp.delete(recursive: true);
  });

  test('policy drops ad-hoc signing for network extension project', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_pol_');
    final File ent = File('${tmp.path}/Ext.entitlements');
    await ent.writeAsString(
      '<key>com.apple.developer.networking.networkextension</key>',
    );
    final File pbx = File('${tmp.path}/W.xcodeproj/project.pbxproj');
    await pbx.create(recursive: true);
    await pbx.writeAsString('SDKROOT = iphoneos;');
    final NativeXcodeLayout layout = NativeXcodeLayout(
      workspacePath: null,
      projectPath: pbx.parent.path,
    );
    final AppleXcodebuildPlan plan =
        await AppleXcodebuildPolicy.planForNativeProject(
      projectRoot: tmp.path,
      layout: layout,
    );
    expect(plan.useAdHocSigning, isFalse);
    expect(plan.destinationArg, 'generic/platform=iOS');
    expect(
      AppleXcodebuildPolicy.xcodebuildSigningAndBuildTail(plan),
      isNot(contains('CODE_SIGN_IDENTITY=-')),
    );
    await tmp.delete(recursive: true);
  });

  test('findMacOnlyNativeXcodeProject prefers VeliMac sibling', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_velimac_');
    final File ws = File('${tmp.path}/Umbrella.xcworkspace/contents.xcworkspacedata');
    await ws.create(recursive: true);
    await ws.writeAsString(
      '<FileRef location = "group:iOS/App.xcodeproj"></FileRef>',
    );
    final File iosPbx = File('${tmp.path}/iOS/App.xcodeproj/project.pbxproj');
    await iosPbx.create(recursive: true);
    await iosPbx.writeAsString('SDKROOT = iphoneos;');
    final File macPbx = File('${tmp.path}/VeliMac/VeliMac.xcodeproj/project.pbxproj');
    await macPbx.create(recursive: true);
    await macPbx.writeAsString('SDKROOT = macosx;');
    final String? mac = await findMacOnlyNativeXcodeProject(tmp.path);
    expect(mac, endsWith('VeliMac.xcodeproj'));
    final NativeXcodeLayout? layout = await resolveNativeXcodeLayout(
      tmp.path,
      destination: NativeTerminalBuildDestination.macHost,
    );
    expect(layout?.projectPath, mac);
    final AppleXcodebuildPlan plan =
        await AppleXcodebuildPolicy.planForNativeProject(
      projectRoot: tmp.path,
      layout: layout!,
      destination: NativeTerminalBuildDestination.macHost,
    );
    expect(plan.destinationArg, 'platform=macOS');
    expect(plan.targetsIosDevice, isFalse);
    await tmp.delete(recursive: true);
  });

  test('macHost on iOS-only project routes to iOS destination + phone install', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_pol_mac_');
    final File ent = File('${tmp.path}/Ext.entitlements');
    await ent.writeAsString(
      '<key>com.apple.developer.networking.networkextension</key>',
    );
    final File pbx = File('${tmp.path}/W.xcodeproj/project.pbxproj');
    await pbx.create(recursive: true);
    await pbx.writeAsString('SDKROOT = iphoneos;');
    final NativeXcodeLayout layout = NativeXcodeLayout(
      workspacePath: null,
      projectPath: pbx.parent.path,
    );
    final AppleXcodebuildPlan plan =
        await AppleXcodebuildPolicy.planForNativeProject(
      projectRoot: tmp.path,
      layout: layout,
      destination: NativeTerminalBuildDestination.macHost,
    );
    expect(plan.destinationArg, 'generic/platform=iOS');
    expect(plan.targetsIosDevice, isTrue);
    expect(plan.useAdHocSigning, isFalse);
    await tmp.delete(recursive: true);
  });

  test('failure log detectors for ad-hoc + NE and platform mismatch', () {
    const String neLog = '''
xcodebuild CODE_SIGN_IDENTITY=- 
error: Provisioning profile doesn't include the network extension entitlement
VeilDNSProxy
''';
    expect(
      failureLogLooksLikeAdHocSigningConflictsWithEntitlements(neLog),
      isTrue,
    );
    const String platLog = '''
-destination platform=macOS
/Applications/Xcode.app/.../iPhoneOS.platform/...
Release-iphoneos
** BUILD FAILED **
''';
    expect(failureLogLooksLikeMacDestinationButIosSdk(platLog), isTrue);

    const String succeededIosOnMac = '''
Mac release build (Terminal)
-destination platform=macOS
Release-iphoneos/Veli.app
** BUILD SUCCEEDED **
The application cannot be opened because it has an incorrect executable format.
▌ Mac 실행: .../Release-iphoneos/Veli.app
''';
    expect(failureLogLooksLikeMacDestinationButIosSdk(succeededIosOnMac), isTrue);
  });
}
