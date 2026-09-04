import 'package:app_delete_assistant/desktop/dart_compile_autofix.dart';
import 'package:app_delete_assistant/desktop/dart_material_icon_autofix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parseDiagnostics reads flutter analyze style lines', () {
    const String log = '''
lib/desktop/foo.dart:116:9: Error: A value of type 'String?' can't be assigned to a variable of type 'String'.
        ? 'Sibling app bundle: x'
        ^
''';
    final List<DartCompileDiagnostic> d =
        DartCompileAutofix.parseDiagnostics(log);
    expect(d, hasLength(1));
    expect(d.first.filePath, 'lib/desktop/foo.dart');
    expect(d.first.line, 116);
    expect(d.first.message, contains("String?"));
  });

  test('patchLineForNullableMismatch widens declared type', () {
    const String line =
        "    final String siblingExtra = isSibling ? 'a' : null;";
    final String? patched = DartCompileAutofix.patchLineForNullableMismatch(
      line: line,
      declaredType: 'String',
    );
    expect(patched, contains('final String? siblingExtra'));
  });

  test('patchLineForNullableMismatch skips already nullable', () {
    const String line = 'final String? x = null;';
    expect(
      DartCompileAutofix.patchLineForNullableMismatch(
        line: line,
        declaredType: 'String',
      ),
      isNull,
    );
  });

  test('patchLineForUnescapedDollarParen escapes shell dollar-paren in strings', () {
    // String content contains literal $(find (what failure_playbook had).
    const String line =
        "      '▌ open -W \"\$(find build/macos/Build/Products/Release -maxdepth 1 '";
    final String? patched =
        DartCompileAutofix.patchLineForUnescapedDollarParen(line);
    expect(patched, contains(r'\$('));
    expect(patched, isNot(equals(line)));
  });

  test('missing Material icon is eligible and patchable', () {
    const String log = '''
lib/features/youtube/presentation/widgets/youtube_podcast_limit_overlay.dart:25:34: Error: Member not found: 'headphones_off'.
                const Icon(Icons.headphones_off, size: 56, color: Colors.white),
''';
    expect(DartCompileAutofix.isEligible(log), isTrue);
    final String? patched = DartMaterialIconAutofix.patchLineForMissingIcon(
      line:
          '                const Icon(Icons.headphones_off, size: 56, color: Colors.white),',
      missingName: 'headphones_off',
      replacementName: 'headset_off',
    );
    expect(patched, contains('Icons.headset_off'));
    expect(patched, isNot(contains('headphones_off')));
  });

  test('parseDiagnostics + dollar escape message is eligible', () {
    const String log = r'''
lib/desktop/failure_playbook.dart:860:20: Error: A '$' has special meaning inside a string, and must be followed by an identifier or an expression in curly braces ({}).
Try adding a backslash (\) to escape the '$'.
      '▌ open -W "$(find build/macos/Build/Products/Release -maxdepth 1 '
                   ^
''';
    expect(DartCompileAutofix.isEligible(log), isTrue);
    final List<DartCompileDiagnostic> d =
        DartCompileAutofix.parseDiagnostics(log);
    expect(d, hasLength(1));
    expect(d.first.line, 860);
  });
}
