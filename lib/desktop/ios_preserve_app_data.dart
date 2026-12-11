/// Shared bash for preserving an iOS app's on-device data across a reinstall.
///
/// A plain `devicectl device install` is an **upgrade** install and keeps the
/// app's data container. But a *fresh* install wipes it — and that happens
/// whenever the app was deleted first, the bundle id changed (e.g. bumping
/// `…dfbeta22` → `…dfbeta23`), or a self-heal uninstalled it on a bundle
/// conflict. That is why schedules / settings / Hive boxes vanish after some
/// rebuilds even though the code never clears them.
///
/// This emits two **best-effort, non-fatal** shell helpers the Terminal build
/// scripts splice in around the install step:
///   1. [helperFunctions] — defines `_df_preserve_backup` / `_df_preserve_restore`.
///   2. Call `_df_preserve_backup` **before** install (old app still present).
///   3. Call `_df_preserve_restore` **after** a successful install.
///
/// Backup uses `devicectl device copy from --source .` (whole container).
/// Restore pushes back only the *persistent* directories — `Documents`,
/// `Library/Preferences` (UserDefaults plist), and `Library/Application
/// Support` (databases / Hive boxes) — with per-file `devicectl device copy
/// to`. Caches, tmp, and logs are intentionally skipped (disposable + large).
///
/// Neither helper ever aborts the build: every device call is guarded, so a
/// missing prior install, an App Store (non-development) signature, or a
/// devicectl hiccup just logs and continues.
///
/// Gate: env `DELETEFIX_PRESERVE_APP_DATA` (default **off** in app settings).
/// Normal `devicectl` **upgrade** install already keeps Documents/DB — proactive
/// copy runs only when you opt in **and** a conflict-uninstall path calls
/// `_df_preserve_backup` explicitly.
///
/// LIMITATION: Screen Time / FamilyControls authorization is bound by iOS to
/// the install identity and **cannot** be copied — only app *data* survives.
/// After a genuine fresh install the user must re-grant Screen Time access;
/// their schedules/settings will already be back so nothing is rebuilt by hand.
class IosPreserveAppData {
  IosPreserveAppData._();

  /// Self-heal capability id advertised in the Terminal script header.
  static const String capability = 'preserve_app_data_across_reinstall';

  /// Bash defining the backup/restore helpers.
  ///
  /// [qDev] and [qBundle] must already be shell-quoted literals (e.g. via the
  /// generator's `_shellQuote`), or shell expressions like `"$DF_DEVICE_ID"`.
  /// [qBundle] may be an empty-quoted string (`''`) when the target bundle id
  /// is unknown — the helpers no-op safely.
  ///
  /// [enabledByDefault] is baked in as the default for the
  /// `DELETEFIX_PRESERVE_APP_DATA` env gate (reflecting the user's Settings
  /// toggle); setting the env var at run time still overrides it.
  static String helperFunctions({
    required String qDev,
    required String qBundle,
    bool enabledByDefault = true,
  }) {
    final String defaultGate = enabledByDefault ? '1' : '0';
    return r'''
# === Delete Fix · 재설치 시 앱 데이터 보존 (preserve_app_data_across_reinstall) ===
# 업그레이드 설치는 데이터를 유지하지만, 앱을 지웠거나 bundle id가 바뀌면 새 설치가
# 되어 Documents/UserDefaults/DB(Hive)가 초기화됩니다. 설치 직전에 컨테이너를 백업하고
# 설치 직후 영구 데이터만 되돌려 스케줄·설정이 사라지지 않게 합니다. (실패해도 빌드는 계속)
DF_PRESERVE_DATA="${DELETEFIX_PRESERVE_APP_DATA:-__DF_DEFAULT_GATE__}"
DF_PRESERVE_BUNDLE=__DF_QBUNDLE__
DF_PRESERVE_DEV=__DF_QDEV__
DF_PRESERVE_DIR=""
# devicectl copy can hang on large containers — hard wall-clock bound (default 120s).
_df_preserve_run_bounded() {
  local _timeout="${DELETEFIX_PRESERVE_COPY_TIMEOUT:-120}"
  local _label="$1"
  shift
  "$@" &
  local _pid=$!
  local _elapsed=0
  while kill -0 "$_pid" 2>/dev/null; do
    if [ "$_elapsed" -ge "$_timeout" ]; then
      echo "▌ Delete Fix self-heal: ${_label} 시간 초과 (${_timeout}s) — 설치 계속"
      kill -TERM "$_pid" 2>/dev/null || true
      /bin/sleep 1
      kill -9 "$_pid" 2>/dev/null || true
      wait "$_pid" 2>/dev/null || true
      return 124
    fi
    /bin/sleep 5
    _elapsed=$((_elapsed + 5))
    if [ "$_elapsed" -ge 10 ]; then
      if [ "$_label" = "앱 데이터 백업" ]; then
        _df_progress_within_phase backup "$_elapsed" "$_timeout" "앱 데이터 백업" "devicectl copy"
      elif [ "$_label" = "데이터 복원" ]; then
        _df_progress_within_phase backup "$_elapsed" "$_timeout" "앱 데이터 복원" "파일 복사"
      else
        _df_progress_within_phase install "$_elapsed" "$_timeout" "$_label" "작업 중"
      fi
    fi
  done
  wait "$_pid"
}
_df_app_installed_on_device() {
  local _bid="$1"
  [ -z "$_bid" ] || [ -z "$DF_PRESERVE_DEV" ] && return 1
  local _tmp _found
  _tmp="$(mktemp -t df_apps_chk.XXXXXX.json)"
  if ! xcrun devicectl device info apps --device "$DF_PRESERVE_DEV" \
       --json-output "$_tmp" >/dev/null 2>/dev/null; then
    rm -f "$_tmp"
    return 1
  fi
  _found="$(/usr/bin/python3 - "$_bid" "$_tmp" <<'PY'
import json, sys
target = (sys.argv[1] if len(sys.argv) > 1 else "").strip()
path = (sys.argv[2] if len(sys.argv) > 2 else "").strip()
if not target or not path:
    raise SystemExit(0)
try:
    with open(path, encoding="utf-8", errors="replace") as f:
        data = json.load(f)
except Exception:
    raise SystemExit(0)
apps = data.get("result", {}).get("apps", data.get("apps", []))
if not isinstance(apps, list):
    raise SystemExit(0)
for a in apps:
    if not isinstance(a, dict):
        continue
    bid = (a.get("bundleIdentifier") or a.get("bundleID") or "").strip()
    if bid == target:
        print("yes")
        break
PY
)"
  rm -f "$_tmp"
  [ "$_found" = "yes" ]
}
_df_preserve_backup_maybe() {
  [ "$DF_PRESERVE_DATA" = "1" ] || return 0
  # Upgrade install keeps the container — skip slow devicectl copy on every run.
  if [ "${DELETEFIX_SKIP_PRESERVE_ON_UPGRADE:-1}" = "1" ]; then
    _df_progress_emit 78 "설치 준비" "업그레이드 · 백업 생략"
    return 0
  fi
  if ! _df_app_installed_on_device "$DF_PRESERVE_BUNDLE"; then
    return 0
  fi
  _df_preserve_backup
}
_df_preserve_backup() {
  [ "$DF_PRESERVE_DATA" = "1" ] || return 0
  [ -n "$DF_PRESERVE_BUNDLE" ] || return 0
  DF_PRESERVE_DIR="$(mktemp -d -t df_appdata.XXXXXX 2>/dev/null || echo "")"
  if [ -z "$DF_PRESERVE_DIR" ]; then
    echo "▌ 데이터 보존: 임시 폴더 생성 실패 — 건너뜀"
    return 0
  fi
  echo "▌ Delete Fix · 앱 데이터 백업 시도 ($DF_PRESERVE_BUNDLE)"
  _df_progress_emit 74 "앱 데이터 백업 시작" ""
  if _df_preserve_run_bounded "앱 데이터 백업" \
       xcrun devicectl device copy from --device "$DF_PRESERVE_DEV" \
       --domain-type appDataContainer --domain-identifier "$DF_PRESERVE_BUNDLE" \
       --source . --destination "$DF_PRESERVE_DIR" >/dev/null 2>&1; then
    echo "▌   ✓ 백업 완료 — 설치 후 자동 복원합니다"
  else
    echo "▌   (백업 불가: 앱 미설치·개발 서명 아님·시간 초과 — 신규 설치로 진행)"
    rm -rf "$DF_PRESERVE_DIR" 2>/dev/null || true
    DF_PRESERVE_DIR=""
  fi
  return 0
}
_df_preserve_restore() {
  [ "$DF_PRESERVE_DATA" = "1" ] || return 0
  [ -n "$DF_PRESERVE_DIR" ] || return 0
  [ -d "$DF_PRESERVE_DIR" ] || return 0
  echo "▌ Delete Fix · 앱 데이터 복원 시도 → 기기"
  local _n=0
  local _rel=""
  while IFS= read -r -d '' _f; do
    _rel="${_f#"$DF_PRESERVE_DIR"/}"
    if _df_preserve_run_bounded "데이터 복원" \
         xcrun devicectl device copy to --device "$DF_PRESERVE_DEV" \
         --domain-type appDataContainer --domain-identifier "$DF_PRESERVE_BUNDLE" \
         --source "$_f" --destination "$_rel" >/dev/null 2>&1; then
      _n=$((_n + 1))
    fi
  done < <(find "$DF_PRESERVE_DIR" -type f \
             \( -path '*/Documents/*' \
                -o -path '*/Library/Preferences/*' \
                -o -path '*/Library/Application Support/*' \) -print0 2>/dev/null)
  if [ "$_n" -gt 0 ]; then
    echo "▌   ✓ $_n개 데이터 파일 복원 완료 (스케줄·설정 유지)"
    echo "▌   참고: Screen Time(가족 제어) 권한은 iOS 정책상 복원 불가 — 앱에서 다시 허용하세요"
  else
    echo "▌   (복원할 영구 데이터 없음)"
  fi
  rm -rf "$DF_PRESERVE_DIR" 2>/dev/null || true
  DF_PRESERVE_DIR=""
  return 0
}
# === end preserve ===
'''
        .replaceAll('__DF_DEFAULT_GATE__', defaultGate)
        .replaceAll('__DF_QBUNDLE__', qBundle)
        .replaceAll('__DF_QDEV__', qDev);
  }
}
