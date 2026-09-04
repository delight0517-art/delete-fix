import 'package:app_delete_assistant/desktop/ios_runner_bundle_patch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('bundleIdLooksLikeExtensionTarget', () {
    test('RunnerTests is not main app', () {
      expect(
        bundleIdLooksLikeExtensionTarget('com.rogan.everytimeReminder.RunnerTests'),
        isTrue,
      );
    });

    test('widget and main app', () {
      expect(
        bundleIdLooksLikeExtensionTarget('com.rogan.everytimeReminder.widget'),
        isTrue,
      );
      expect(
        bundleIdLooksLikeExtensionTarget('com.example.app.widget'),
        isTrue,
      );
      expect(
        bundleIdLooksLikeExtensionTarget('com.rogan.everytimeReminder'),
        isFalse,
      );
    });

    test('Isle appex suffixes', () {
      expect(
        bundleIdLooksLikeExtensionTarget(
          'com.isle.app.isle.dev.dfbeta22.IsleDeviceActivityMonitor',
        ),
        isTrue,
      );
      expect(
        bundleIdLooksLikeExtensionTarget(
          'com.isle.app.isle.dev.dfbeta22.IsleSafariContentBlocker',
        ),
        isTrue,
      );
      expect(
        bundleIdLooksLikeExtensionTarget('com.isle.app.isle.dev.dfbeta22'),
        isFalse,
      );
    });
  });

  group('resolveMainAppBundleIdFromPbxText', () {
    test('picks Runner over RunnerTests and widget', () {
      const text = '''
PRODUCT_BUNDLE_IDENTIFIER = com.rogan.everytimeReminder;
PRODUCT_BUNDLE_IDENTIFIER = com.rogan.everytimeReminder.RunnerTests;
PRODUCT_BUNDLE_IDENTIFIER = com.rogan.everytimeReminder.widget;
''';
      expect(
        resolveMainAppBundleIdFromPbxText(text),
        'com.rogan.everytimeReminder',
      );
    });

    test('picks Isle main over appex targets', () {
      const text = '''
PRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev.dfbeta22;
PRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev.dfbeta22.IsleDeviceActivityMonitor;
PRODUCT_BUNDLE_IDENTIFIER = com.isle.app.isle.dev.dfbeta22.IsleSafariContentBlocker;
''';
      expect(
        resolveMainAppBundleIdFromPbxText(text),
        'com.isle.app.isle.dev.dfbeta22',
      );
    });
  });
}
