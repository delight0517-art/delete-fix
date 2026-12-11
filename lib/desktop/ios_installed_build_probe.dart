/// Bash helpers to read the installed app's CFBundleVersion from CoreDevice
/// JSON without polluting command substitution with devicectl's human table.
abstract final class IosInstalledBuildProbe {
  IosInstalledBuildProbe._();

  static const String capability = 'installed_build_probe_json_stdout';

  /// Defines `_df_normalize_build_stamp`, `_df_build_stamps_match`,
  /// `_df_installed_build_version`.
  static String bashHelperBlock() => r'''
# === Delete Fix · installed build probe (JSON stdout-safe) ===
_df_normalize_build_stamp() {
  local _raw="${1:-}"
  [ -n "$_raw" ] || return 0
  local _line _tok
  while IFS= read -r _line; do
    _tok="$(printf '%s' "$_line" | tr -d ' \r\t')"
    [ -n "$_tok" ] || continue
    case "$_tok" in
      *[!0-9]*)
        continue
        ;;
    esac
    if [ "${#_tok}" -le 12 ]; then
      printf '%s' "$_tok"
      return 0
    fi
  done <<EOF
$_raw
EOF
  return 0
}
_df_build_stamps_match() {
  local _a="$(_df_normalize_build_stamp "$1")"
  local _b="$(_df_normalize_build_stamp "$2")"
  [ -n "$_a" ] && [ -n "$_b" ] && [ "$_a" = "$_b" ]
}
_df_installed_build_version() {
  local _bid="$1"
  [ -z "$_bid" ] && return 0
  local _tmp _ver
  _tmp="$(mktemp -t df_apps.XXXXXX.json)"
  if ! xcrun devicectl device info apps --device "$DF_DEVICE_ID" \
       --json-output "$_tmp" >/dev/null 2>/dev/null; then
    rm -f "$_tmp"
    return 0
  fi
  _ver="$(/usr/bin/python3 - "$_bid" "$_tmp" <<'PY'
import json
import re
import sys

target = (sys.argv[1] if len(sys.argv) > 1 else "").strip()
path = (sys.argv[2] if len(sys.argv) > 2 else "").strip()
if not target or not path:
    raise SystemExit(0)
try:
    with open(path, encoding="utf-8", errors="replace") as f:
        data = json.load(f)
except Exception:
    raise SystemExit(0)

def walk(node):
    if isinstance(node, dict):
        bid = (
            node.get("bundleIdentifier")
            or node.get("bundleID")
            or node.get("identifier")
            or ""
        )
        if str(bid).strip() == target:
            build = (
                node.get("buildVersion")
                or node.get("bundleVersion")
                or node.get("CFBundleVersion")
                or ""
            )
            build = str(build).strip()
            if build and re.fullmatch(r"[0-9]{1,12}", build):
                print(build)
                raise SystemExit(0)
        for v in node.values():
            walk(v)
    elif isinstance(node, list):
        for v in node:
            walk(v)

walk(data)
PY
)"
  rm -f "$_tmp"
  [ -n "$_ver" ] || return 0
  _df_normalize_build_stamp "$_ver"
}
_df_bundle_installed_on_device() {
  local _bid="$1"
  local _tmp
  [ -z "$_bid" ] && return 1
  _tmp="$(mktemp -t df_apps.XXXXXX.json)"
  if ! xcrun devicectl device info apps --device "$DF_DEVICE_ID" \
       --json-output "$_tmp" >/dev/null 2>/dev/null; then
    rm -f "$_tmp"
    return 1
  fi
  if /usr/bin/python3 - "$_bid" "$_tmp" <<'PY'
import json
import sys

target = (sys.argv[1] if len(sys.argv) > 1 else "").strip()
path = (sys.argv[2] if len(sys.argv) > 2 else "").strip()
if not target or not path:
    raise SystemExit(1)
try:
    with open(path, encoding="utf-8", errors="replace") as f:
        data = json.load(f)
except Exception:
    raise SystemExit(1)

def walk(node):
    if isinstance(node, dict):
        bid = (
            node.get("bundleIdentifier")
            or node.get("bundleID")
            or node.get("identifier")
            or ""
        )
        if str(bid).strip() == target:
            raise SystemExit(0)
        for v in node.values():
            walk(v)
    elif isinstance(node, list):
        for v in node:
            walk(v)

walk(data)
raise SystemExit(1)
PY
  then
    rm -f "$_tmp"
    return 0
  fi
  rm -f "$_tmp"
  return 1
}
# === end installed build probe ===
''';
}
