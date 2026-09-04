import 'package:app_delete_assistant/desktop/ios_terminal_recipe_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('IosTerminalRecipeGuard', () {
    test('assert passes when mirror recipe uses safe cd only', () {
      const String canonical =
          '/Users/me/Desktop/AI chat, Educate/app';
      const String safe =
          '/Users/me/Library/Caches/DeleteFix/flutter_space_safe_paths/abc/mirror';

      expect(
        () => IosTerminalRecipeGuard.assertExecutableLinesUseSafeRoot(
          recipe: '''
# 원본: $canonical
cd '$safe'
flutter build ios --release
DF_APP='$safe/build/ios/iphoneos/Runner.app'
''',
          canonicalRoot: canonical,
          safeBuildRoot: safe,
          usedMirror: true,
        ),
        returnsNormally,
      );
    });

    test('assert fails when executable cd still uses comma path', () {
      const String canonical =
          '/Users/me/Desktop/AI chat, Educate/app';
      const String safe =
          '/Users/me/Library/Caches/DeleteFix/flutter_space_safe_paths/abc/mirror';

      expect(
        () => IosTerminalRecipeGuard.assertExecutableLinesUseSafeRoot(
          recipe: "cd '$canonical'\nflutter build ios --release",
          canonicalRoot: canonical,
          safeBuildRoot: safe,
          usedMirror: true,
        ),
        throwsStateError,
      );
    });

    test('bashPathGuardAfterCd mentions rsync mirror self-heal', () {
      final String guard = IosTerminalRecipeGuard.bashPathGuardAfterCd();
      expect(guard, contains('Delete Fix'));
      expect(guard, contains('rsync'));
      expect(guard, contains('flutter_space_safe_paths'));
    });
  });
}
