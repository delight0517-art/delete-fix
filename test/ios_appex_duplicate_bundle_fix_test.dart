import 'package:app_delete_assistant/desktop/ios_appex_duplicate_bundle_fix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const duplicateIsleSnippet = '''
		390170DE78F902E3EAC1DEB2 /* Debug */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				APPLICATION_EXTENSION_API_ONLY = YES;
				CODE_SIGN_ENTITLEMENTS = IsleSafariContentBlocker/IsleSafariContentBlocker.entitlements;
				INFOPLIST_FILE = IsleSafariContentBlocker/Info.plist;
				PRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev;
				PRODUCT_NAME = "\$(TARGET_NAME)";
				SKIP_INSTALL = YES;
			};
			name = Debug;
		};
		3E31AD222C8F6B4B66F27E7C /* Debug */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				APPLICATION_EXTENSION_API_ONLY = YES;
				CODE_SIGN_ENTITLEMENTS = IsleShareExtension/IsleShareExtension.entitlements;
				INFOPLIST_FILE = IsleShareExtension/Info.plist;
				PRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev;
				PRODUCT_NAME = "\$(TARGET_NAME)";
				SKIP_INSTALL = YES;
			};
			name = Debug;
		};
PRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev;
''';

  group('patchAppexTargetsSharingMainBundleIdInPbxText', () {
    test('assigns unique ids per extension folder', () {
      final String out = patchAppexTargetsSharingMainBundleIdInPbxText(
        duplicateIsleSnippet,
        mainBundleId: 'com.isle.app.isle.dev',
      );
      expect(
        out,
        contains(
          'PRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev.IsleSafariContentBlocker;',
        ),
      );
      expect(
        out,
        contains(
          'PRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev.IsleShareExtension;',
        ),
      );
      expect(
        out,
        isNot(contains(
          'APPLICATION_EXTENSION_API_ONLY = YES;'
          '\n\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev;',
        )),
      );
    });

    test('leaves already-prefixed extension ids unchanged', () {
      const ok = '''
				APPLICATION_EXTENSION_API_ONLY = YES;
				INFOPLIST_FILE = IsleShareExtension/Info.plist;
				PRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev.IsleShareExtension;
''';
      final String out = patchAppexTargetsSharingMainBundleIdInPbxText(
        ok,
        mainBundleId: 'com.isle.app.isle.dev',
      );
      expect(out, ok);
    });
  });

  group('pbxprojHasAppexSharingMainBundleId', () {
    test('detects duplicate appex main id', () {
      expect(
        pbxprojHasAppexSharingMainBundleId(
          duplicateIsleSnippet,
          'com.isle.app.isle.dev',
        ),
        isTrue,
      );
    });
  });
}
