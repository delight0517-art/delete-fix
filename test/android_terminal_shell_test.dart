import 'package:app_delete_assistant/desktop/android_manual_terminal_recipe.dart';
import 'package:app_delete_assistant/desktop/android_terminal_shell.dart';
import 'package:app_delete_assistant/desktop/failure_patterns.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('copy block uses EXPORT_APK variable for paths with parentheses', () {
    final String block = AndroidTerminalShell.copyApkToExportBlock();
    expect(block, contains(r'"$EXPORT_APK"'));
    expect(block, contains(r'dirname "$EXPORT_APK"'));
    expect(block, isNot(contains('(카톡용)/')));
  });

  test('copy AAB block rejects apk paths', () {
    final String block = AndroidTerminalShell.copyAabToExportBlock();
    expect(block, contains('EXPORT_AAB must end with .aab'));
    expect(block, contains('AAB build expected .aab'));
    expect(block, isNot(contains('EXPORT_APK')));
  });

  test('manual recipe uses EXPORT_APK and safe cd', () async {
    final String recipe = await AndroidManualTerminalRecipe.build(
      projectRoot: '/Users/me/creator tool/20videoeditor',
      exportApkPath:
          '/Users/me/Desktop/Delete Fix Android (카톡용)/20videoeditor_카톡용.apk',
      includeDeleteFixScriptLine: false,
    );
    expect(recipe, contains('EXPORT_APK='));
    expect(recipe, contains('PROJECT_ROOT='));
    expect(recipe, contains(r'cd "$PROJECT_ROOT"'));
    expect(recipe, contains(r'mkdir -p "$(dirname "$EXPORT_APK")"'));
  });

  test('clipboard recipe is exec-only', () async {
    final String clip = await AndroidManualTerminalRecipe.buildForClipboard(
      projectRoot: '/Users/me/creator tool/20videoeditor',
      exportApkPath:
          '/Users/me/Desktop/Delete Fix Android (카톡용)/20videoeditor_카톡용.apk',
    );
    expect(clip, contains('exec bash'));
    expect(clip, isNot(contains('mkdir -p')));
    expect(clip, isNot(contains('flutter build apk')));
  });

  test('detects zsh paste failure log', () {
    expect(
      failureLogLooksLikeZshAndroidRecipePasteFailure(
        'zsh: no matches found: (카톡용)/20videoeditor_카톡용.apk',
      ),
      isTrue,
    );
  });
}
