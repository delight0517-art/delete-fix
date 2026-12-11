import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:app_delete_assistant/desktop/receive_sharing_intent_extension_fix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const String sampleLog = '''
Swift Compiler Error (Xcode): 'addApplicationDelegate' is unavailable in application extensions for iOS: Disallowed in plugins used in app extensions
/Users/test-user/.pub-cache/hosted/pub.dev/receive_sharing_intent-1.8.1/ios/Classes/SwiftReceiveSharingIntentPlugin.swift:30:18
Encountered error while building for device.
''';

  test('detects receive_sharing_intent extension plugin error', () {
    expect(
      failureLogLooksLikeReceiveSharingIntentExtensionPlugin(sampleLog),
      isTrue,
    );
    expect(ReceiveSharingIntentExtensionFix.matches(sampleLog), isTrue);
  });

  test('patchSourceForTest wraps addApplicationDelegate', () {
    const String before = '''
    public static func register(with registrar: FlutterPluginRegistrar) {
        registrar.addMethodCallDelegate(instance, channel: channel)
        registrar.addApplicationDelegate(instance)
    }
''';
    final String? after =
        ReceiveSharingIntentExtensionFix.patchSourceForTest(before);
    expect(after, isNotNull);
    expect(after!, contains('#if !APPLICATION_EXTENSION'));
    expect(after, contains('registrar.addApplicationDelegate(instance)'));
    expect(after, contains('#endif'));
  });

  test('python autofix source is wired', () {
    expect(
      ReceiveSharingIntentExtensionFix.pythonAutofixSource,
      contains('rsishareext-autofix'),
    );
  });
}
