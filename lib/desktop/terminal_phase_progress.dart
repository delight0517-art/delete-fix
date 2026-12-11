import 'terminal_log_timestamps.dart';

/// Standardized **진행 NN% · 약 MM% 남음** lines for external Terminal scripts
/// and parsers for mirroring into the job drawer + in-app console.
abstract final class TerminalPhaseProgress {
  TerminalPhaseProgress._();

  /// Self-heal capability id (runtime ensure + install-route embed).
  static const String capability = 'terminal_phase_progress_ensure';

  static final RegExp _callsEmitRe = RegExp(r'_df_progress_emit\s+');

  /// True when the script invokes `_df_progress_emit` (not only defines it).
  static bool scriptCallsProgressEmit(String script) =>
      _callsEmitRe.hasMatch(script);

  /// True when `_df_progress_emit()` function body is embedded.
  static bool scriptDefinesProgressHelpers(String script) =>
      script.contains('_df_progress_emit()');

  /// Returns a short issue when calls exist without a definition.
  static String? integrityIssue(String script) {
    if (!scriptCallsProgressEmit(script)) return null;
    if (scriptDefinesProgressHelpers(script)) return null;
    return '_df_progress_emit 호출은 있는데 정의(_df_progress_emit)가 없음';
  }

  /// Machine-readable prefix — grep-friendly for log mirror + failure hints.
  static const String linePrefix = '▌ Delete Fix · 진행 ';

  /// Parsed from a single log line, or null if not a progress line.
  static TerminalPhaseProgressSnapshot? tryParseLine(String line) {
    final String t = TerminalLogTimestamps.stripLeadingPrefix(line.trimRight());
    if (!t.startsWith(linePrefix)) return null;
    final RegExp re = RegExp(
      r'^▌ Delete Fix · 진행 (\d+)% · 약 (\d+)% 남음 · (.+)$',
    );
    final Match? m = re.firstMatch(t);
    if (m == null) return null;
    return TerminalPhaseProgressSnapshot(
      donePercent: int.tryParse(m.group(1)!) ?? 0,
      remainingPercent: int.tryParse(m.group(2)!) ?? 0,
      label: m.group(3)!.trim(),
    );
  }

  /// Embeddable bash: `_df_progress_emit`, `_df_progress_within_phase`, phase
  /// weight table for the iPhone external Terminal pipeline.
  static String bashHelperBlock() => r'''
# === Delete Fix · Terminal phase progress (진행 % · 남음 % · ETA hint) ===
_df_progress_emit() {
  local _done="$1"
  local _label="$2"
  local _detail="${3:-}"
  local _remain=$((100 - _done))
  [ "$_remain" -lt 0 ] && _remain=0
  [ "$_done" -gt 100 ] && _done=100
  if [ -n "$_detail" ]; then
    echo "▌ Delete Fix · 진행 ${_done}% · 약 ${_remain}% 남음 · ${_label} · ${_detail}"
  else
    echo "▌ Delete Fix · 진행 ${_done}% · 약 ${_remain}% 남음 · ${_label}"
  fi
}
# Map sub-step elapsed/max into overall pipeline percent (phase start–end).
_df_progress_within_phase() {
  local _phase="$1" _elapsed="$2" _max="$3" _label="$4" _extra="${5:-}"
  local _start=0 _end=100 _span _pct _detail=""
  case "$_phase" in
    pub)    _start=2;  _end=10 ;;
    pods)   _start=10; _end=18 ;;
    build)  _start=18; _end=74 ;;
    backup) _start=74; _end=82 ;;
    install)_start=82; _end=96 ;;
    launch) _start=96; _end=100 ;;
    *)      _start=0;  _end=100 ;;
  esac
  _span=$((_end - _start))
  [ "$_span" -lt 1 ] && _span=1
  _max="${_max:-1}"
  case "$_max" in
    ''|0|*[!0-9]*) _max=1 ;;
  esac
  _elapsed="${_elapsed:-0}"
  case "$_elapsed" in
    ''|*[!0-9]*) _elapsed=0 ;;
  esac
  if [ "$_max" -lt 1 ] 2>/dev/null; then _max=1; fi
  if [ "$_max" -gt 0 ] 2>/dev/null; then
    _pct=$((_start + (_elapsed * _span) / _max))
  else
    _pct=$_start
  fi
  [ "$_pct" -gt "$_end" ] && _pct=$_end
  if [ -n "$_extra" ]; then
    _detail="${_elapsed}s/${_max}s · $_extra"
  else
    _detail="${_elapsed}s/${_max}s"
  fi
  _df_progress_emit "$_pct" "$_label" "$_detail"
}
# === end phase progress ===
''';

  /// Runtime self-heal for **cached** scripts: defines progress helpers when a
  /// stale generator omitted them (e.g. native + preserve backup off).
  ///
  /// Placed in [TerminalScriptHeader.bashPreamble] so every Terminal exec
  /// heals before the build/install body runs.
  static String bashRuntimeEnsureBlock() {
    final String helpers = bashHelperBlock().trimRight();
    return '''
# === Delete Fix · runtime self-heal: missing _df_progress_emit ===
if ! declare -F _df_progress_emit >/dev/null 2>&1; then
  if /usr/bin/grep -q '_df_progress_emit()' "\$0" 2>/dev/null; then
    : # 정의가 스크립트 뒤쪽에 있음 — 중복 eval 삽입 생략 (division-by-zero 방지)
  elif /usr/bin/grep -qE '_df_progress_emit[[:space:]]' "\$0" 2>/dev/null; then
    echo "▌ Delete Fix self-heal · _df_progress_emit 정의 누락 — 진행률 헬퍼 자동 삽입 (cached script)"
    eval "\$(cat <<'DELETEFIX_PROGRESS_HELPERS'
$helpers
DELETEFIX_PROGRESS_HELPERS
)"
  fi
fi
# === end runtime progress self-heal ===
''';
  }
}

class TerminalPhaseProgressSnapshot {
  const TerminalPhaseProgressSnapshot({
    required this.donePercent,
    required this.remainingPercent,
    required this.label,
  });

  final int donePercent;
  final int remainingPercent;
  final String label;

  double get doneFraction => (donePercent.clamp(0, 100)) / 100.0;

  String get phaseSummary =>
      '진행 $donePercent% · 약 $remainingPercent% 남음 · $label';
}
