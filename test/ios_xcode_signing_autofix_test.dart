import 'dart:io';

import 'package:app_delete_assistant/desktop/ios_xcode_signing_autofix.dart';
import 'package:app_delete_assistant/desktop/ios_xcode_signing_preflight.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isPlaceholderBundleId detects templates', () {
    expect(
      IosXcodeSigningPreflight.isPlaceholderBundleId('com.yourname.devlogai'),
      isTrue,
    );
    expect(
      IosXcodeSigningPreflight.isPlaceholderBundleId('com.rogan.devlogai'),
      isFalse,
    );
    expect(IosXcodeSigningPreflight.isPlaceholderBundleId(''), isTrue);
  });

  test('injectSigningIntoPbxproj adds DEVELOPMENT_TEAM on app configs', () {
    const String sample = '''
		44C0F869647A6C019A42ED36 /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				PRODUCT_BUNDLE_IDENTIFIER = com.yourname.devlogai;
				PRODUCT_NAME = DevLogAI;
			};
			name = Release;
		};
''';
    final String out = IosXcodeSigningAutofix.injectSigningIntoPbxprojForTest(
      sample,
      developmentTeam: '87L326K7LW',
    );
    expect(out, contains('DEVELOPMENT_TEAM = 87L326K7LW;'));
    expect(out, contains('CODE_SIGN_STYLE = Automatic;'));
  });

  test('applyToPbxproj patches bundle id and team on disk', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('df_sign_');
    final File pbx = File('${tmp.path}/project.pbxproj');
    await pbx.writeAsString('''
		CFG /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				INFOPLIST_FILE = App/Info.plist;
				PRODUCT_BUNDLE_IDENTIFIER = com.yourname.demo;
				TARGETED_DEVICE_FAMILY = "1,2";
			};
			name = Release;
		};
''');
    final IosXcodeSigningFixResult r = await IosXcodeSigningAutofix.applyToPbxproj(
      pbxprojFile: pbx,
      developmentTeam: 'ABCDEFGHIJ',
      replaceBundleId: 'com.testuser.demo',
    );
    expect(r.readyForBuild, isTrue);
    final String text = await pbx.readAsString();
    expect(text, contains('DEVELOPMENT_TEAM = ABCDEFGHIJ;'));
    expect(text, contains('PRODUCT_BUNDLE_IDENTIFIER = com.testuser.demo;'));
    await tmp.delete(recursive: true);
  });
}
