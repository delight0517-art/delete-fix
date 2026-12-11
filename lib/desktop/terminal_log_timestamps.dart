/// Wall-clock + elapsed timestamps on **external Terminal** output.
///
/// Every line tee'd through [_df_tee_ts_pipe] shows when a step happened and
/// how many minutes into the run it was — in Terminal.app, the log file, and
/// the Delete Fix job drawer mirror.
abstract final class TerminalLogTimestamps {
  TerminalLogTimestamps._();

  /// `[22:48:32 +2m15s]` — optional leading prefix on mirrored log lines.
  static final RegExp leadingPrefix = RegExp(
    r'^\[\d{2}:\d{2}:\d{2} \+[^\]]+\] ',
  );

  static String stripLeadingPrefix(String line) {
    if (!leadingPrefix.hasMatch(line)) return line;
    final int end = line.indexOf('] ');
    if (end < 0) return line;
    return line.substring(end + 2);
  }

  /// Bash helpers — included from [TerminalScriptHeader.bashPreamble].
  static const String bashBlock = r'''
# === Delete Fix · Terminal timestamps (wall clock + elapsed) ===
export DELETEFIX_START_EPOCH="${DELETEFIX_START_EPOCH:-$(date +%s)}"
_df_elapsed_tag() {
  local _now _sec _min _rem
  _now="$(date +%s)"
  _sec=$((_now - DELETEFIX_START_EPOCH))
  [ "$_sec" -lt 0 ] && _sec=0
  _min=$((_sec / 60))
  _rem=$((_sec % 60))
  if [ "$_min" -gt 0 ]; then
    printf '+%dm%02ds' "$_min" "$_rem"
  else
    printf '+%ds' "$_sec"
  fi
}
_df_ts_prefix() {
  printf '[%s %s]' "$(date '+%H:%M:%S')" "$(_df_elapsed_tag)"
}
_df_echo_ts() {
  printf '%s %s\n' "$(_df_ts_prefix)" "$*"
}
# Prefix every stdout/stderr line for Terminal + log mirror.
# Usage: cmd 2>&1 | _df_tee_ts_pipe "$LOG"
#        cmd 2>&1 | _df_tee_ts_pipe -a "$LOG"
_df_tee_ts_pipe() {
  local _append=0
  if [ "${1:-}" = "-a" ]; then
    _append=1
    shift
  fi
  local _log="$1"
  while IFS= read -r _line || [ -n "${_line:-}" ]; do
    printf '%s %s\n' "$(_df_ts_prefix)" "$_line"
  done | if [ "$_append" -eq 1 ]; then /usr/bin/tee -a "$_log"; else /usr/bin/tee "$_log"; fi
}
# === end Terminal timestamps ===
''';
}
