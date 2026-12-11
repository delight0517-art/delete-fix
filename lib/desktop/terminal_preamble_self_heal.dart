import 'terminal_phase_progress.dart';

/// Single hub for **cached Terminal script preamble** self-heal.
///
/// Stale-script patches that used to live as separate `if … exec bash` blocks
/// in [TerminalScriptHeader.bashPreamble] are registered here: one detect pass,
/// one Python apply, **at most one** re-exec per process.
abstract final class TerminalPreambleSelfHeal {
  TerminalPreambleSelfHeal._();

  /// Marker written after a successful preamble heal pass (grep gate).
  static const String healedMarker = '# DELETEFIX_PREAMBLE_HEALED=1';

  static final RegExp _healedMarkerLine = RegExp(
    r'^# DELETEFIX_PREAMBLE_HEALED=1\s*$',
    multiLine: true,
  );

  static bool hasHealedMarkerLine(String script) =>
      _healedMarkerLine.hasMatch(script);

  static const String blockStart =
      '# === Delete Fix · preamble self-heal (single pass · no duplicate exec) ===';

  static const String blockEnd = '# === end preamble self-heal ===';

  /// Glued fast-path bash (`pub getfi`) — not valid `pub get` + newline + `fi`.
  static const String fastPathFiGluedPattern =
      r"'[^']+/flutter' pub getfi";

  /// Body-only scan — never match strings inside the self-heal hub itself.
  static String scriptBodyAfterPreamble(String script) {
    final RegExp endLine = RegExp(
      r'^# === end preamble self-heal ===\s*$',
      multiLine: true,
    );
    final Iterable<RegExpMatch> matches = endLine.allMatches(script);
    if (matches.isEmpty) return script;
    final RegExpMatch last = matches.last;
    final int after = last.end;
    if (after >= script.length) return '';
    if (script[after] == '\n') {
      return script.substring(after + 1);
    }
    return script.substring(after);
  }

  /// One coordinated preamble block — append after catalog echo in bashPreamble.
  static String bashBlock() => r'''
# === Delete Fix · preamble self-heal (single pass · no duplicate exec) ===
if [ -z "${DELETEFIX_PREAMBLE_HEAL_PASS:-}" ]; then
  export DELETEFIX_PREAMBLE_HEAL_PASS=1
  if /usr/bin/grep -q "^# DELETEFIX_PREAMBLE_HEALED=1" "$0" 2>/dev/null; then
    : # generator-fresh or prior successful heal — skip body scan
  else
    _df_preamble_dirty=0
    _df_body_file="$(mktemp -t df_preamble_body.XXXXXX)"
    _df_pub_getfi_rx="$(printf '%s' "'[^']+/flutter' pub getfi")"
    /usr/bin/sed -n '/^# === end preamble self-heal ===$/,$p' "$0" | /usr/bin/tail -n +2 > "$_df_body_file"
    /usr/bin/grep -qE "^[[:space:]]*/bin/wait\b" "$_df_body_file" 2>/dev/null && _df_preamble_dirty=1
    /usr/bin/grep -qE "$_df_pub_getfi_rx" "$_df_body_file" 2>/dev/null && _df_preamble_dirty=1
    /usr/bin/grep -qx fifi "$_df_body_file" 2>/dev/null && _df_preamble_dirty=1
    /usr/bin/grep -q 'DF_TARGET_BUNDLE="${DF_TARGET_BUNDLE:-' "$_df_body_file" 2>/dev/null && _df_preamble_dirty=1
    if [ "$_df_preamble_dirty" -eq 1 ]; then
      echo "▌ Delete Fix self-heal · cached Terminal 스크립트 preamble 패치 (단일 패스)"
      /usr/bin/python3 - "$0" <<'DELETEFIX_PREAMBLE_PY'
import re
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8", errors="replace").read()
orig = text

# /bin/wait → builtin wait (macOS has no /bin/wait binary)
text = re.sub(r"(?m)^([ \t]*)/bin/wait\b", r"\1wait", text)

# Fast-path fi glue: pub getfi / fifi only — never touch valid pub get + newline + fi
needle = "' pub " + "getfi"
if needle in text:
    text = text.replace(needle, "' pub get" + chr(10) + "fi")
text = re.sub(r"^fifi$", "fi" + chr(10) + "fi", text, flags=re.M)

# Quoted DF_TARGET_BUNDLE default (literal single quotes in value)
text = text.replace(
    'DF_TARGET_BUNDLE="${DF_TARGET_BUNDLE:-',
    'DF_TARGET_BUNDLE=${DF_TARGET_BUNDLE:-',
)
text = text.replace(chr(39) + '}"', chr(39) + '})')

# Drop obsolete per-patch preamble blocks from older Delete Fix builds
text = re.sub(
    r"(?ms)^if ! command -v /bin/wait.*?^fi\n",
    "",
    text,
    count=1,
)
text = re.sub(
    r"(?ms)^if ! command -v wait .*?^fi\n",
    "",
    text,
    count=1,
)
text = re.sub(
    r"(?ms)^if ! /usr/bin/grep -q \"\^# DELETEFIX_FASTPATH_FI_HEALED=1\".*?^fi\n",
    "",
    text,
    count=1,
)
text = re.sub(
    r"(?ms)^if /usr/bin/grep -qE \"DF_TARGET_BUNDLE=\\\"\\\$\{DF_TARGET_BUNDLE:-\".*?^fi\n",
    "",
    text,
    count=1,
)

if "# DELETEFIX_PREAMBLE_HEALED=1" not in text:
    text = text.replace(
        "#!/bin/bash\n",
        "#!/bin/bash\n# DELETEFIX_PREAMBLE_HEALED=1\n",
        1,
    )

if text != orig:
    open(path, "w", encoding="utf-8").write(text)
DELETEFIX_PREAMBLE_PY
      /usr/bin/sed -n '/^# === end preamble self-heal ===$/,$p' "$0" | /usr/bin/tail -n +2 > "$_df_body_file"
      if /usr/bin/grep -qE "^[[:space:]]*/bin/wait\b|$_df_pub_getfi_rx" "$_df_body_file" 2>/dev/null || /usr/bin/grep -qx fifi "$_df_body_file" 2>/dev/null \
        || /usr/bin/grep -q 'DF_TARGET_BUNDLE="${DF_TARGET_BUNDLE:-' "$_df_body_file" 2>/dev/null; then
        rm -f "$_df_body_file"
        echo "▌ Delete Fix · preamble self-heal 실패 — iPhone 탭 「Terminal에서 빌드」로 재생성하세요."
        exit 1
      fi
      rm -f "$_df_body_file"
      exec bash "$0" "$@"
    else
      rm -f "$_df_body_file"
      if ! /usr/bin/grep -q "^# DELETEFIX_PREAMBLE_HEALED=1" "$0" 2>/dev/null; then
        echo "▌ Delete Fix self-heal · preamble marker stamp (no re-exec — avoids duplicate banner)"
        /usr/bin/python3 - "$0" <<'DELETEFIX_PREAMBLE_STAMP'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8", errors="replace").read()
if "# DELETEFIX_PREAMBLE_HEALED=1" not in text:
    text = text.replace(
        "#!/bin/bash\n",
        "#!/bin/bash\n# DELETEFIX_PREAMBLE_HEALED=1\n",
        1,
    )
    open(path, "w", encoding="utf-8").write(text)
DELETEFIX_PREAMBLE_STAMP
      fi
    fi
  fi
fi
# === end preamble self-heal ===
''';

  /// Replace a stale/corrupted preamble hub with the current [bashBlock].
  static String replacePreambleHealBlock(String script) {
    final int start = script.indexOf(blockStart);
    if (start < 0) return script;
    final RegExp endLine = RegExp(
      r'^# === end preamble self-heal ===\s*$',
      multiLine: true,
    );
    final Iterable<RegExpMatch> endMatches = endLine.allMatches(script, start);
    if (endMatches.isEmpty) return script;
    final RegExpMatch end = endMatches.first;
    if (end.start <= start) return script;
    var tail = script.substring(end.end);
    if (tail.startsWith('\n')) tail = tail.substring(1);
    while (tail.contains(blockStart)) {
      final int dup = tail.indexOf(blockStart);
      final Iterable<RegExpMatch> dupEnds =
          endLine.allMatches(tail, dup);
      if (dupEnds.isEmpty) break;
      final RegExpMatch dupEnd = dupEnds.first;
      tail = tail.substring(dupEnd.end);
      if (tail.startsWith('\n')) tail = tail.substring(1);
    }
    return '${script.substring(0, start)}${bashBlock()}$tail';
  }

  /// Strip legacy per-issue preamble `if` blocks (generator / on-disk heal).
  static String stripObsoletePreambleBlocks(String script) {
    var out = script;
    final List<RegExp> legacy = <RegExp>[
      RegExp(
        r'^if ! command -v /bin/wait.*?^fi\n',
        multiLine: true,
        dotAll: true,
      ),
      RegExp(
        r'^if ! command -v wait .*?^fi\n',
        multiLine: true,
        dotAll: true,
      ),
      RegExp(
        r'^if ! /usr/bin/grep -q "\^# DELETEFIX_FASTPATH_FI_HEALED=1".*?^fi\n',
        multiLine: true,
        dotAll: true,
      ),
    ];
    for (final RegExp pattern in legacy) {
      while (pattern.hasMatch(out)) {
        out = out.replaceFirst(pattern, '');
      }
    }
    return _stripLegacyDfTargetPreamble(out);
  }

  static const String _legacyDfTargetPreambleStart =
      r'if /usr/bin/grep -qE "DF_TARGET_BUNDLE=\"\$\{DF_TARGET_BUNDLE:-"';

  /// String-based strip — regex `$0` / `\{` in grep lines is fragile.
  static String _stripLegacyDfTargetPreamble(String script) {
    var out = script;
    final RegExp closingFi = RegExp(r'^fi\n', multiLine: true);
    while (true) {
      final int start = out.indexOf(_legacyDfTargetPreambleStart);
      if (start < 0 || start > 8192) break;
      final int lineStart = start == 0 ? 0 : out.lastIndexOf('\n', start - 1) + 1;
      if (lineStart > 0 && out.substring(lineStart, start).trim().isNotEmpty) {
        break;
      }
      final Match? close = closingFi.allMatches(out, start).firstOrNull;
      if (close == null) break;
      final int end = close.end;
      out = '${out.substring(0, lineStart)}${out.substring(end)}';
    }
    return out;
  }

  /// Generator-time / on-disk preamble sanitize (before write or heal).
  static String applyGeneratorSanitize(String script) {
    var out = replacePreambleHealBlock(script);
    out = stripObsoletePreambleBlocks(out);
    final int end = out.indexOf(blockEnd);
    if (end >= 0) {
      final RegExp endLine = RegExp(
        r'^# === end preamble self-heal ===\s*$',
        multiLine: true,
      );
      final RegExpMatch? endMatch = endLine.allMatches(out).lastOrNull;
      if (endMatch != null) {
        final int splitAt = endMatch.end;
        final String head = out.substring(
          0,
          splitAt + (splitAt < out.length && out[splitAt] == '\n' ? 1 : 0),
        );
        var body = out.substring(head.length);
        body = body.replaceAllMapped(
          RegExp(r'^([ \t]*)/bin/wait\b', multiLine: true),
          (m) => '${m.group(1) ?? ''}wait',
        );
        body = _fixFastPathFiGlueOnText(body);
        body = body.replaceAll(
          'DF_TARGET_BUNDLE="\${DF_TARGET_BUNDLE:-',
          'DF_TARGET_BUNDLE=\${DF_TARGET_BUNDLE:-',
        );
        body = body.replaceAllMapped(
          RegExp(r'''(\$\{DF_TARGET_BUNDLE:-'[^']+'\})"''', multiLine: true),
          (Match m) => m.group(1)!,
        );
        out = head + body;
      }
    } else {
      out = out.replaceAllMapped(
        RegExp(r'^([ \t]*)/bin/wait\b', multiLine: true),
        (m) => '${m.group(1) ?? ''}wait',
      );
      out = fixFastPathFiGlue(out);
      out = out.replaceAll(
        'DF_TARGET_BUNDLE="\${DF_TARGET_BUNDLE:-',
        'DF_TARGET_BUNDLE=\${DF_TARGET_BUNDLE:-',
      );
      out = out.replaceAllMapped(
        RegExp(r'''(\$\{DF_TARGET_BUNDLE:-'[^']+'\})"''', multiLine: true),
        (Match m) => m.group(1)!,
      );
    }
    if (!hasHealedMarkerLine(out) && out.contains('#!/bin/bash')) {
      out = out.replaceFirst(
        '#!/bin/bash\n',
        '#!/bin/bash\n$healedMarker\n',
      );
    }
    return out;
  }

  /// Fix glued `pub getfi` / `fifi` in script body (not preamble hub).
  static String fixFastPathFiGlue(String script) {
    final int end = script.indexOf(blockEnd);
    if (end < 0) return _fixFastPathFiGlueOnText(script);
    final int endLine = script.indexOf('\n', end);
    if (endLine < 0) return _fixFastPathFiGlueOnText(script);
    final String head = script.substring(0, endLine + 1);
    final String body = script.substring(endLine + 1);
    return head + _fixFastPathFiGlueOnText(body);
  }

  static String _fixFastPathFiGlueOnText(String script) {
    if (!script.contains('pub getfi') &&
        !RegExp(r'^fifi$', multiLine: true).hasMatch(script) &&
        !script.contains(r'''fi\b", "' pub get\nfi", t)''')) {
      return script;
    }
    var out = script.replaceAll(RegExp(r"' pub getfi\b"), "' pub get\nfi");
    out = out.replaceAll(RegExp(r'^fifi$', multiLine: true), 'fi\nfi');
    out = out.replaceAllMapped(
      RegExp(
        r'''t = re\.sub\(r"' pub get\r?\nfi\\b", "' pub get\\nfi", t\)''',
      ),
      (_) =>
          "t = t.replace(\"' pub \" + \"getfi\", \"' pub get\" + chr(10) + \"fi\")",
    );
    out = out.replaceAll(
      r't = re.sub(r"^fifi$", "fi\nfi", t, flags=re.M)',
      r't = re.sub(r"^fifi$", "fi" + chr(10) + "fi", t, flags=re.M)',
    );
    return out;
  }

  /// True when script still needs glued fast-path repair.
  static bool scriptNeedsFastPathFiGlue(String script) {
    final String body = scriptBodyAfterPreamble(script);
    return RegExp(fastPathFiGluedPattern).hasMatch(body) ||
        RegExp(r'^fifi$', multiLine: true).hasMatch(body);
  }

  /// True when any preamble-level issue remains in the **body** (not the hub).
  static bool scriptNeedsPreambleHeal(String script) {
    if (hasHealedMarkerLine(script)) return false;
    final String body = scriptBodyAfterPreamble(script);
    if (RegExp(r'^[ \t]*/bin/wait\b', multiLine: true).hasMatch(body)) {
      return true;
    }
    if (scriptNeedsFastPathFiGlue(script)) return true;
    if (body.contains('DF_TARGET_BUNDLE="\${DF_TARGET_BUNDLE:-')) return true;
    if (RegExp(r'^if ! command -v /bin/wait', multiLine: true).hasMatch(body)) {
      return true;
    }
    if (RegExp(r'^if ! command -v wait ', multiLine: true).hasMatch(body)) {
      return true;
    }
    if (body.contains('DELETEFIX_FASTPATH_FI_HEALED=1') &&
        body.contains(
          'if ! /usr/bin/grep -q "^# DELETEFIX_FASTPATH_FI_HEALED=1"',
        )) {
      return true;
    }
    if (TerminalPhaseProgress.scriptCallsProgressEmit(body) &&
        !TerminalPhaseProgress.scriptDefinesProgressHelpers(body)) {
      return true;
    }
    return false;
  }
}
