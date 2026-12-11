import 'dart:io';

import 'package:flutter/services.dart';

import 'terminal_script_header.dart';

/// Build **Delete Fix itself** in Terminal.app (not iPhone targets).
///
/// Use when in-app 「Delete Fix 최신 빌드」 fails or would crash the GUI.
abstract final class DeleteFixSelfBuildTerminal {
  DeleteFixSelfBuildTerminal._();

  static String recipe({
    required String repoRoot,
    bool fast = true,
    bool fullClean = false,
  }) {
    final String root = repoRoot.trim();
    final String q = _shellQuote(root);
    final String flag = fullClean ? '--full-clean' : '--fast';
    final StringBuffer b = StringBuffer();
    for (final String line in TerminalScriptHeader.commentLines(
      scriptKind: 'Delete Fix self-build (macOS)',
      extraLine: '한 줄씩 실행하거나 전체를 붙여 넣어도 됩니다.',
    )) {
      b.writeln(line);
    }
    b.writeln('');
    b.writeln('cd $q');
    b.writeln(r'export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"');
    b.writeln('./scripts/build_release.sh $flag');
    b.writeln('');
    b.writeln('# 완료 후 (선택)');
    b.writeln('open -a "/Applications/Delete Fix.app"');
    return b.toString();
  }

  static Future<void> copyRecipe({
    required String repoRoot,
    bool fast = true,
    bool fullClean = false,
  }) async {
    await Clipboard.setData(
      ClipboardData(
        text: recipe(
          repoRoot: repoRoot,
          fast: fast,
          fullClean: fullClean,
        ),
      ),
    );
  }

  /// Opens Terminal and runs [recipe] as an executable script.
  static Future<bool> launch({
    required String repoRoot,
    bool fast = true,
    bool fullClean = false,
  }) async {
    final String root = repoRoot.trim();
    final String home = Platform.environment['HOME'] ?? '/tmp';
    final String cache =
        '$home/Library/Caches/dev.rogan.deletefix';
    final Directory dir = Directory(cache);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final String scriptPath = '$cache/delete_fix_self_build.sh';
    final String body = recipe(repoRoot: root, fast: fast, fullClean: fullClean)
        .split('\n')
        .where((String line) => !line.trimLeft().startsWith('#'))
        .join('\n');
    final String script = '''${TerminalScriptHeader.bashPreamble(
      scriptKind: 'Delete Fix self-build (macOS)',
    )}set -euo pipefail
$body
echo ""
echo "✓ Delete Fix 빌드 스크립트 종료 (exit \$?)"
read -r -p "Enter 키로 Terminal 창을 닫을 수 있어요…" _
''';
    await File(scriptPath).writeAsString(script);
    await Process.run('chmod', <String>['+x', scriptPath]);
    final ProcessResult r = await Process.run(
      'osascript',
      <String>[
        '-e',
        'tell application "Terminal"\n'
            '  do script "exec bash ${_shellQuote(scriptPath)}"\n'
            '  activate\n'
            'end tell',
      ],
    );
    return r.exitCode == 0;
  }

  static String _shellQuote(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";
}
