import 'app_build_identity.dart';
import 'self_heal_catalog.dart';
import 'terminal_log_timestamps.dart';
import 'terminal_phase_progress.dart';
import 'terminal_preamble_self_heal.dart';

/// Standard header for Terminal scripts and copy-paste recipes so debug logs
/// show which **Delete Fix** build generated them.
abstract final class TerminalScriptHeader {
  TerminalScriptHeader._();

  static String get stamp {
    final AppBuildIdentity i = AppBuildIdentity.instance;
    return i.isLoaded ? i.uiStamp : 'Delete Fix';
  }

  static String get versionPlusBuild {
    final AppBuildIdentity i = AppBuildIdentity.instance;
    return i.isLoaded ? i.versionPlusBuild : '?';
  }

  /// One-liner that, when pasted into zsh, enables `#` as a comment for
  /// the rest of the line-by-line paste. Without this, zsh prints
  /// `zsh: command not found: #` for every comment line in our recipes —
  /// purely noise but it hides the real output. The line is a no-op in
  /// bash because the `[[ -n $ZSH_VERSION ]]` test fails there.
  ///
  /// Place this **before** any `#` comment line in clipboard recipes.
  static const String zshCommentsEnableLine =
      '[[ -n "\${ZSH_VERSION:-}" ]] && setopt interactive_comments 2>/dev/null || true';

  /// `#` comment lines (safe for bash and zsh paste).
  static List<String> commentLines({
    required String scriptKind,
    String? extraLine,
  }) {
    final List<String> out = <String>[
      '# Delete Fix · $stamp',
      '# Script: $scriptKind',
      '# App: ${AppBuildIdentity.instance.isLoaded ? AppBuildIdentity.instance.appName : 'Delete Fix'} · build $versionPlusBuild',
      '# Paste this block when reporting Terminal issues to support / Cursor.',
    ];
    if (extraLine != null && extraLine.trim().isNotEmpty) {
      out.add('# $extraLine');
    }
    return out;
  }

  /// Visible first line in Terminal after the script starts.
  static String echoStartLine({required String scriptKind}) =>
      'echo "\$(_df_ts_prefix) ▶ $stamp · $scriptKind"';

  /// Lines to place immediately after `#!/bin/bash` (includes shebang).
  static String bashPreamble({
    required String scriptKind,
    String? extraComment,
  }) {
    final StringBuffer b = StringBuffer()..writeln('#!/bin/bash');
    // Generator-fresh scripts skip the stamp-only re-exec path in preamble heal.
    b.writeln(TerminalPreambleSelfHeal.healedMarker);
    for (final String line in commentLines(
      scriptKind: scriptKind,
      extraLine: extraComment,
    )) {
      b.writeln(line);
    }
    b.writeln(TerminalLogTimestamps.bashBlock);
    b.write(TerminalPreambleSelfHeal.bashBlock());
    b.writeln(TerminalPhaseProgress.bashRuntimeEnsureBlock());
    b.writeln(
      "printf '\\033]0;%s\\007' ${_singleQuote('$stamp · $scriptKind')}",
    );
    // Terminal Python autofix `rsishareext` (receive_sharing_intent + Share Extension).
    b.writeln(
      r'if ! /usr/bin/grep -q "DELETEFIX_AUTOFIX_RSISHAREEXT" "$0" 2>/dev/null; then',
    );
    b.writeln(r'  echo ""');
    b.writeln(
      r'  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"',
    );
    b.writeln(
      r'  echo "▌ 🚨 구버전 Terminal 스크립트 — receive_sharing_intent 자동 수리(rsishareext) 없음"',
    );
    b.writeln(
      r'  echo "▌ Delete Fix 앱 → iPhone 탭 → 「Terminal에서 빌드」로 스크립트를 **다시 생성**하세요."',
    );
    b.writeln(
      r'  echo "▌ (터미널에서 exec bash …/term_build_*.sh 만 직접 실행하면 옛 스크립트가 남을 수 있어요)"',
    );
    b.writeln(
      '  echo "▌ 앱 우하단 배지가 Delete Fix · $versionPlusBuild 이상인지 확인하세요."',
    );
    b.writeln(
      r'  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"',
    );
    b.writeln(r'fi');
    // Visible banner lines run **after** preamble heal so stamp-only re-exec
    // never duplicates them on first launch of a fresh script.
    b.writeln(echoStartLine(scriptKind: scriptKind));
    b.writeln(
      'echo "\$(_df_ts_prefix) ▌ [source] generator=$stamp script=$scriptKind ts=\$(date +\'%Y%m%d_%H%M%S\')"',
    );
    b.writeln(
      'echo "▌ [self-heal] catalog=v1 caps=${SelfHealCatalog.generatorCapabilitiesCsv()} '
      'ledger=v1 min_build=${SelfHealCatalog.genRemedyLedger}"',
    );
    return b.toString();
  }

  /// Clipboard / job-log blocks (no shebang).
  ///
  /// Prepends a one-line zsh-comments-enable so that pasting the whole
  /// block into the user's default zsh shell doesn't generate
  /// `zsh: command not found: #` for every comment line. The line is a
  /// no-op in bash (`setopt` fails → `|| true`) and only triggers under
  /// zsh. Without this, the recipe still runs (zsh just complains about
  /// each `#`) but the noise hides the real output.
  static String recipePreamble({
    required String scriptKind,
    String? extraComment,
  }) {
    final StringBuffer b = StringBuffer();
    b.writeln(
      '[[ -n "\${ZSH_VERSION:-}" ]] && setopt interactive_comments 2>/dev/null || true',
    );
    for (final String line in commentLines(
      scriptKind: scriptKind,
      extraLine: extraComment,
    )) {
      b.writeln(line);
    }
    b.writeln('# Run:');
    return b.toString();
  }

  static String _singleQuote(String value) =>
      "'${value.replaceAll("'", "'\\''")}'";
}
