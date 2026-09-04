/// CoreDevice `tunnelState: unavailable` / `ddiServicesAvailable: false` →
/// `devicectl install` 1011 self-heal + ios-deploy(lockdownd) fallback.
abstract final class IosCoredeviceTunnelWarmup {
  IosCoredeviceTunnelWarmup._();

  static const List<String> koreanGuidanceLines = <String>[
    '▌ 🚨 iPhone 설치 실패 — **빌드는 이미 성공**했어요',
    '▌ iPhone이 연결·잠금 해제돼 있어도, 아래면 devicectl 설치는 실패합니다:',
    '▌   · CoreDevice `tunnelState: unavailable`',
    '▌   · `ddiServicesAvailable: false` (개발자 디스크 이미지 미탑재)',
    '▌   · Flutter `code -27` / 무선만 보이고 USB 터널 없음',
    '▌ ──────────────────────────────────────────────',
    '▌ 【1】 **USB 케이블로 직결** (무선만이면 터널이 안 잡히는 경우 많음)',
    '▌ 【2】 Xcode → Window → Devices and Simulators 열기 (DDI 워밍업)',
    '▌ 【3】 Delete Fix → iPhone 탭 → 새로고침 → 「Terminal에서 빌드」',
    '▌ ──────────────────────────────────────────────',
    '▌ 💡 최신 스크립트: 터널 워밍업 후 **ios-deploy** 우회 설치도 시도합니다.',
  ];

  /// Bash helpers injected before devicectl install in Terminal recipes.
  static const String bashHelperSnippet = r'''
_DF_CDEV_LIST_CACHE=""
_DF_CDEV_LIST_CACHE_TS=0
_df_coredevice_list_json_file() {
  local _out="$1"
  local _now _age
  _now="$(/bin/date +%s)"
  if [ -n "$_DF_CDEV_LIST_CACHE" ] && [ -f "$_DF_CDEV_LIST_CACHE" ] && [ "$_DF_CDEV_LIST_CACHE_TS" -gt 0 ]; then
    _age=$((_now - _DF_CDEV_LIST_CACHE_TS))
    if [ "$_age" -lt 60 ]; then
      /bin/cp "$_DF_CDEV_LIST_CACHE" "$_out" 2>/dev/null && [ -s "$_out" ] && return 0
    fi
  fi
  rm -f "$_out"
  # JSON goes to the file; human table still prints on stdout — must discard
  # or `udid="$(_df_ios_udid_for_coredevice)"` captures the table as UDID.
  if ! xcrun devicectl list devices --json-output "$_out" >/dev/null 2>/dev/null || [ ! -s "$_out" ]; then
    return 1
  fi
  _DF_CDEV_LIST_CACHE="$_out"
  _DF_CDEV_LIST_CACHE_TS=$_now
  return 0
}
_df_coredevice_list_json() {
  xcrun devicectl list devices --json-output - 2>/dev/null
}
_df_coredevice_print_status_ko() {
  local _tmp
  _tmp="$(mktemp -t df_cdev.XXXXXX.json)"
  if ! _df_coredevice_list_json_file "$_tmp"; then
    rm -f "$_tmp"
    return 0
  fi
  /usr/bin/python3 - "$DF_DEVICE_ID" "$_tmp" <<'PY'
import json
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
for d in (data.get("result") or {}).get("devices") or []:
    if (d.get("identifier") or "").strip() != target:
        continue
    dev = d.get("deviceProperties") or {}
    conn = d.get("connectionProperties") or {}
    hw = d.get("hardwareProperties") or {}
    name = dev.get("name") or hw.get("marketingName") or "?"
    ts = conn.get("tunnelState") or "?"
    ddi = dev.get("ddiServicesAvailable")
    pair = conn.get("pairingState") or "?"
    udid = hw.get("udid") or "?"
    transport = conn.get("transportType") or "?"
    print("▌   기기: %s" % name)
    print("▌   CoreDevice UUID: %s" % target)
    print("▌   hardware UDID: %s" % udid)
    print("▌   연결: %s · tunnelState: %s · pairing: %s · ddiServices: %s" % (transport, ts, pair, ddi))
    raise SystemExit(0)
PY
  rm -f "$_tmp"
}
_df_coredevice_tunnel_ready() {
  local _tmp _py_rc
  _tmp="$(mktemp -t df_cdev.XXXXXX.json)"
  if ! _df_coredevice_list_json_file "$_tmp"; then
    rm -f "$_tmp"
    return 1
  fi
  /usr/bin/python3 - "$DF_DEVICE_ID" "$_tmp" <<'PY'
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
devices = (data.get("result") or {}).get("devices") or []
for d in devices:
    if (d.get("identifier") or "").strip() != target:
        continue
    conn = d.get("connectionProperties") or {}
    ts = (conn.get("tunnelState") or "").strip().lower()
    if ts in ("connected", "available"):
        raise SystemExit(0)
raise SystemExit(1)
PY
  _py_rc=$?
  rm -f "$_tmp"
  return "$_py_rc"
}
_df_run_with_timeout() {
  local _secs="$1"
  local _what="$2"
  shift 2
  "$@" &
  local _pid=$!
  local _el=0
  while kill -0 "$_pid" 2>/dev/null; do
    if [ "$_el" -ge "$_secs" ]; then
      echo "▌ Delete Fix self-heal: ${_what} 시간 초과 (${_secs}s) — 다음 단계로 진행"
      kill -TERM "$_pid" 2>/dev/null || true
      /bin/sleep 1
      kill -9 "$_pid" 2>/dev/null || true
      wait "$_pid" 2>/dev/null || true
      return 124
    fi
    if [ "$_el" -gt 0 ] && [ $((_el % 10)) -eq 0 ]; then
      echo "▌   ${_what} 대기 중… (${_el}s / 최대 ${_secs}s)"
    fi
    /bin/sleep 2
    _el=$((_el + 2))
  done
  wait "$_pid"
  return $?
}
_df_open_xcode_for_coredevice() {
  echo "▌ Delete Fix · Xcode 실행 (Devices 창 — CoreDevice DDI 워밍업)"
  open -a Xcode 2>/dev/null || true
  /bin/sleep 4
}
_df_update_host_ddis() {
  echo "▌ Delete Fix · host Developer Disk Images 동기화 (Xcode DDI)…"
  local _log
  _log="$(mktemp -t df_ddi.XXXXXX.log)"
  _df_run_with_timeout 90 "host DDI 동기화" \
    /bin/bash -c 'xcrun devicectl manage ddis update --include-xcode > "$1" 2>&1' _ "$_log" || true
  /usr/bin/sed 's/^/▌   /' "$_log" 2>/dev/null || true
  rm -f "$_log"
}
_df_warm_coredevice_tunnel() {
  if _df_coredevice_tunnel_ready; then
    echo "▌ ✓ CoreDevice 터널 이미 connected — DDI·Xcode 워밍업 생략 (~90초 절약)"
    _df_coredevice_print_status_ko || true
    if declare -F _df_fp_record_tunnel_warm >/dev/null 2>&1; then
      _df_fp_record_tunnel_warm
    fi
    return 0
  fi
  if [ "${DF_FP_SKIP_TUNNEL_HEAVY:-0}" = "1" ]; then
    if _df_coredevice_tunnel_ready; then
      echo "▌ Delete Fix fast-path · CoreDevice 터널 이미 connected — DDI·Xcode 워밍업 생략 (~90초 절약)"
      _df_coredevice_print_status_ko || true
      if declare -F _df_fp_record_tunnel_warm >/dev/null 2>&1; then
        _df_fp_record_tunnel_warm
      fi
      return 0
    fi
  fi
  _df_coredevice_print_status_ko || true
  _df_update_host_ddis
  _df_open_xcode_for_coredevice
  echo "▌ Delete Fix · CoreDevice 터널 워밍업 (list + device info details)…"
  xcrun devicectl list devices >/dev/null 2>&1 || true
  /bin/sleep 1
  _df_run_with_timeout 45 "CoreDevice device info" \
    /bin/bash -c 'xcrun devicectl device info details --device "$1" >/dev/null 2>&1' sh "$DF_DEVICE_ID" || true
  /bin/sleep 1
  local _i=0
  while [ "$_i" -lt 15 ]; do
    if _df_coredevice_tunnel_ready; then
      echo "▌ ✓ CoreDevice 터널 준비됨 — devicectl 설치를 진행합니다"
      if declare -F _df_fp_record_tunnel_warm >/dev/null 2>&1; then
        _df_fp_record_tunnel_warm
      fi
      return 0
    fi
    _i=$((_i + 1))
    echo "▌   CoreDevice 터널 확인 중… ($_i/15) — **폰은 연결돼 있어도** poll이 잠깐 unavailable일 수 있음"
    xcrun devicectl list devices >/dev/null 2>&1 || true
    /bin/sleep 2
  done
  echo "▌ ℹ 터널 poll은 unavailable — **그래도 devicectl 설치를 시도합니다** (이 단계에서 터널이 붙는 경우 많음)"
  echo "▌   (무선만이면 USB 직결을 권장 · ios-deploy 우회도 대기 중)"
  return 1
}
_df_sanitize_ios_hardware_udid() {
  local _raw="$1"
  local _udid
  _udid="$(printf '%s\n' "$_raw" | /usr/bin/grep -E '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$' | /usr/bin/tail -1)"
  if [ -n "$_udid" ]; then
    printf '%s' "$_udid"
    return 0
  fi
  _udid="$(printf '%s\n' "$_raw" | /usr/bin/grep -Eo '[0-9A-Fa-f]{8,40}' | /usr/bin/tail -1)"
  [ -n "$_udid" ] && printf '%s' "$_udid"
}
_df_ios_udid_for_coredevice() {
  local _tmp _py_rc _udid _clean
  _tmp="$(mktemp -t df_cdev.XXXXXX.json)"
  if ! _df_coredevice_list_json_file "$_tmp"; then
    rm -f "$_tmp"
    return 1
  fi
  _udid="$(/usr/bin/python3 - "$DF_DEVICE_ID" "$_tmp" <<'PY'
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
for d in (data.get("result") or {}).get("devices") or []:
    if (d.get("identifier") or "").strip() != target:
        continue
    hw = d.get("hardwareProperties") or {}
    udid = (hw.get("udid") or "").strip()
    if udid:
        print(udid)
        raise SystemExit(0)
raise SystemExit(1)
PY
)"
  _py_rc=$?
  rm -f "$_tmp"
  if [ "$_py_rc" -eq 0 ] && [ -n "$_udid" ]; then
    _clean="$(_df_sanitize_ios_hardware_udid "$_udid")"
    if [ -n "$_clean" ]; then
      if [ "$_clean" != "$_udid" ]; then
        echo "▌ Delete Fix self-heal · ios-deploy UDID 정리 (devicectl 표 출력 혼입 제거)" >&2
      fi
      printf '%s' "$_clean"
      return 0
    fi
  fi
  return 1
}
_df_resolve_ios_deploy_bin() {
  if command -v ios-deploy >/dev/null 2>&1; then
    command -v ios-deploy
    return 0
  fi
  if [ -x /opt/homebrew/bin/ios-deploy ]; then
    echo /opt/homebrew/bin/ios-deploy
    return 0
  fi
  if [ -x /usr/local/bin/ios-deploy ]; then
    echo /usr/local/bin/ios-deploy
    return 0
  fi
  return 1
}
_df_try_ios_deploy_install() {
  local _app="$1"
  [ -z "$_app" ] && return 1
  local _bin _udid
  _bin="$(_df_resolve_ios_deploy_bin)" || {
    echo "▌ ⚠ ios-deploy 없음 — brew install ios-deploy 후 재시도"
    return 1
  }
  _udid="$(_df_ios_udid_for_coredevice)" || {
    echo "▌ ⚠ hardware UDID 를 devicectl 목록에서 찾지 못함"
    return 1
  }
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ Delete Fix self-heal: devicectl 불가 — ios-deploy(lockdownd) 설치"
  echo "▌   (iPhone 연결됐어도 CoreDevice DDI 터널이 꺼져 있으면 이 경로가 필요)"
  echo "▌   ios-deploy: $_bin · UDID: $_udid"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  "$_bin" --id "$_udid" --bundle "$_app" --no-wifi 2>&1 | tee -a "$DF_INSTALL_LOG"
  local _rc="${PIPESTATUS[0]}"
  if /usr/bin/grep -q 'InstallComplete' "$DF_INSTALL_LOG" 2>/dev/null; then
    echo "▌ ✓ ios-deploy InstallComplete — 설치 성공 (launch 단계는 devicectl 로 이어짐)"
    return 0
  fi
  return "$_rc"
}
_df_install_log_looks_like_ddi_stall_or_timeout() {
  if [ "${DF_INSTALL_EXIT:-0}" -eq 124 ]; then
    return 0
  fi
  /usr/bin/grep -q 'Enabling developer disk image services' "$DF_INSTALL_LOG" 2>/dev/null
}
_df_install_ios_deploy_fallback_if_needed() {
  local _app="$1"
  [ -z "$_app" ] && return 1
  if [ "${DF_INSTALL_EXIT:-0}" -eq 0 ]; then
    return 0
  fi
  if /usr/bin/grep -q 'InstallComplete' "$DF_INSTALL_LOG" 2>/dev/null; then
    DF_INSTALL_EXIT=0
    return 0
  fi
  echo "▌ Delete Fix self-heal: devicectl 실패/타임아웃 (exit ${DF_INSTALL_EXIT}) — ios-deploy(lockdownd) 우회"
  _df_try_ios_deploy_install "$_app"
  DF_INSTALL_EXIT=$?
  return "$DF_INSTALL_EXIT"
}
_df_devicectl_launch_bounded() {
  local _dev="$1"
  local _bundle="$2"
  local _log="$3"
  local _timeout="${DELETEFIX_LAUNCH_TIMEOUT:-45}"
  xcrun devicectl device process launch --device "$_dev" "$_bundle" 2>&1 | tee "$_log" &
  local _pid=$!
  local _elapsed=0
  while kill -0 "$_pid" 2>/dev/null; do
    /bin/sleep 2
    _elapsed=$((_elapsed + 2))
    if [ "$_elapsed" -ge "$_timeout" ]; then
      echo "▌ Delete Fix self-heal: devicectl launch 시간 초과 (${_timeout}s) — **설치는 완료** · 홈 화면에서 앱을 탭하세요"
      kill -TERM "$_pid" 2>/dev/null || true
      /bin/sleep 1
      kill -9 "$_pid" 2>/dev/null || true
      wait "$_pid" 2>/dev/null || true
      return 124
    fi
  done
  wait "$_pid"
  return $?
}
_df_pick_fallback_device() {
  local _tmp _pick
  _tmp="$(mktemp -t df_cdev.XXXXXX.json)"
  if ! _df_coredevice_list_json_file "$_tmp"; then
    rm -f "$_tmp"
    return 0
  fi
  _pick="$(/usr/bin/python3 - "$DF_DEVICE_HINT" "$DF_DEVICE_ID" "$_tmp" <<'PY'
import json
import sys

hint = (sys.argv[1] if len(sys.argv) > 1 else "").strip().lower()
prefer = (sys.argv[2] if len(sys.argv) > 2 else "").strip()
path = (sys.argv[3] if len(sys.argv) > 3 else "").strip()
if not path:
    raise SystemExit(0)
try:
    with open(path, encoding="utf-8", errors="replace") as f:
        data = json.load(f)
except Exception:
    raise SystemExit(0)

rows = []
for d in (data.get("result") or {}).get("devices") or []:
    hw = d.get("hardwareProperties") or {}
    if (hw.get("reality") or "").strip().lower() == "simulator":
        continue
    dt = (hw.get("deviceType") or "").strip().lower()
    if "iphone" not in dt and "ipad" not in dt and "ipod" not in dt:
        continue
    ident = (d.get("identifier") or "").strip()
    if not ident:
        continue
    dev = d.get("deviceProperties") or {}
    conn = d.get("connectionProperties") or {}
    name = (dev.get("name") or hw.get("marketingName") or "").strip()
    ts = (conn.get("tunnelState") or "").strip().lower()
    score = 0
    if ident == prefer:
        score += 60
    if ts == "connected":
        score += 120
    elif ts == "available":
        score += 70
    elif ts == "unavailable":
        score -= 10
    if (conn.get("pairingState") or "").strip().lower() == "paired":
        score += 25
    if hint and hint in name.lower():
        score += 35
    rows.append((score, ident))

if not rows:
    raise SystemExit(0)
rows.sort(key=lambda x: x[0], reverse=True)
print(rows[0][1])
PY
)"
  rm -f "$_tmp"
  if [ -n "$_pick" ]; then
    printf '%s' "$_pick"
  fi
}
''';

  static const String bashInstallFailureReportSnippet = r'''
deletefix_report_install_device_not_found() {
  if ! /usr/bin/grep -qE 'Built build/ios/iphoneos|✓ Built build/ios' "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  if ! /usr/bin/grep -qiE 'CoreDeviceError error 1011|CoreDeviceError error 1000|unable to locate a device matching|device was not found|0xe8000067' "$DELETEFIX_LOG" 2>/dev/null; then
    return 1
  fi
  echo ""
  echo "▌ 🚨 Delete Fix · iPhone 설치 실패 (빌드는 성공)"
  echo "▌ iPhone은 연결돼 있어도 CoreDevice DDI 터널이 꺼지면 devicectl 이 실패합니다."
  echo "▌ ──────────────────────────────────────────────"
  echo "▌ 【1】 **USB 케이블 직결** (무선만이면 tunnel unavailable 인 경우 많음)"
  echo "▌ 【2】 Xcode → Window → Devices and Simulators"
  echo "▌ 【3】 Delete Fix iPhone 탭 → 새로고침 → 「Terminal에서 빌드」"
  echo "▌ 로그: $DELETEFIX_LOG"
  return 0
}
deletefix_log_build_succeeded() {
  /usr/bin/grep -qE 'Built build/ios/iphoneos|✓ Built build/ios' "$DELETEFIX_LOG" 2>/dev/null
}
deletefix_log_install_succeeded() {
  /usr/bin/grep -q 'App installed:' "$DELETEFIX_LOG" 2>/dev/null \
    || /usr/bin/grep -q 'installed bundle id (per devicectl):' "$DELETEFIX_LOG" 2>/dev/null \
    || /usr/bin/grep -q 'InstallComplete' "$DELETEFIX_LOG" 2>/dev/null \
    || /usr/bin/grep -q 'ios-deploy InstallComplete' "$DELETEFIX_LOG" 2>/dev/null
}
deletefix_recover_install_success_exit() {
  if ! deletefix_log_install_succeeded; then
    return 1
  fi
  echo ""
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "▌ ✓ Delete Fix · **iPhone 설치 성공** (devicectl · App installed)"
  echo "▌ 스크립트 종료 코드만 비정상이었어요 — 폰 미연결이 **아닙니다**."
  echo "▌ iPhone 홈 화면 / App Library에서 앱을 직접 열어 확인하세요."
  echo "▌ (자동 실행이 안 됐으면 Delete Fix iPhone 탭 → 「실행」)"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  return 0
}
''';

}
