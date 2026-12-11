import 'package:flutter_test/flutter_test.dart';

import 'package:app_delete_assistant/desktop/failure_patterns.dart';

void main() {
  test('detects flutter_inappwebview AppCompat verifyReleaseResources', () {
    const String log = '''
Execution failed for task ':flutter_inappwebview:verifyReleaseResources'.
> Android resource linking failed
  ERROR: resource style/Base.V22.Theme.AppCompat not found.
''';
    expect(failureLogLooksLikeAndroidResourceLinkingAppCompat(log), isTrue);
  });

  test('does not match unrelated Gradle noise', () {
    expect(
      failureLogLooksLikeAndroidResourceLinkingAppCompat('BUILD SUCCESSFUL'),
      isFalse,
    );
  });

  test('detects broken compileSdk on BaseExtension in kts', () {
    const String log = '''
e: build.gradle.kts:71:27: Unresolved reference: compileSdk
Script compilation errors:
  Line 71:             val current = compileSdk ?: 0
''';
    expect(failureLogLooksLikeAndroidCompileSdkKtsScriptError(log), isTrue);
  });
}
