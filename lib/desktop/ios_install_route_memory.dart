import 'dart:convert';
import 'dart:io';

import 'ios_install_stall_guard.dart';
import 'project_build_fast_path.dart';
import 'silent_log.dart';
import 'terminal_phase_progress.dart';

/// Per-project **install route memory** — which path got the app on the phone
/// fastest (devicectl vs ios-deploy), and when to skip slow steps.
///
/// Complements [ProjectBuildFastPath] pipeline skips (pub/pod/tunnel).
abstract final class IosInstallRouteMemory {
  IosInstallRouteMemory._();

  static const String capability = 'ios_install_route_memory';

  /// Kill devicectl and try ios-deploy when install log shows no progress.
  static int stallSwitchSeconds({BuildFastPathProfile? profile}) {
    if (profile != null && profile.devicectlStallCount >= 2) {
      return 45;
    }
    return IosInstallStallGuard.stallAutopilotSeconds(
      lastSuccessWallSeconds: profile?.lastDevicectlInstallSec,
    );
  }

  /// Prefer ios-deploy first when memory says it won before or devicectl stalled.
  static bool preferIosDeployFirst(BuildFastPathProfile? profile) {
    if (profile == null) return false;
    if (profile.installMethod == 'ios_deploy') return true;
    if (profile.devicectlStallCount >= 2) return true;
    final int? d = profile.lastDevicectlInstallSec;
    final int? i = profile.lastIosDeployInstallSec;
    if (d != null && i != null && d > 75 && i < d) return true;
    return false;
  }

  static Future<void> recordFromTerminalLog({
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    required String logText,
  }) async {
    final int? installSec = _parseInstallSec(logText);
    final String? method = _parseInstallMethod(logText);
    final bool stalled = logText.contains('install-route: devicectl 진행 없음') ||
        logText.contains('devicectl 설치 진행 없음') ||
        (logText.contains('설치 시간 초과') &&
            logText.contains('devicectl'));
    final bool fresh = logText.contains('백업 불가: 앱 미설치') ||
        logText.contains('신규 설치로 진행');

    final BuildFastPathProfile? prev = await ProjectBuildFastPath.loadProfile(
      projectRoot: projectRoot,
      bundleId: bundleId,
      platform: 'ios',
    );

    await ProjectBuildFastPath.recordIosTerminalSuccess(
      projectRoot: projectRoot,
      bundleId: bundleId,
      deviceId: deviceId,
      installMethod: method,
      installSec: installSec,
      devicectlStallEvent: stalled,
      lastInstallWasFresh: fresh,
      prev: prev,
    );
  }

  /// Records stall / timeout without counting as a successful build+install pass.
  static Future<void> recordInstallFailureFromLog({
    required String projectRoot,
    required String bundleId,
    required String deviceId,
    required String logText,
  }) async {
    final bool installFailed = logText.contains('iPhone 설치 실패') ||
        logText.contains('설치 시간 초과') ||
        logText.contains('install-route: devicectl 진행 없음');
    if (!installFailed) return;

    final bool stalled = logText.contains('install-route: devicectl 진행 없음') ||
        logText.contains('devicectl 설치 진행 없음') ||
        (logText.contains('설치 시간 초과') &&
            logText.contains('devicectl'));

    try {
      final File f = File(
        '${projectRoot.trim()}/runtime/logs/iphone_last_install.json',
      );
      if (await f.exists()) {
        await f.writeAsString(
          '{"install_sec":0,"unreliable":true,"at":"${DateTime.now().toUtc().toIso8601String()}","source":"install_failure"}',
          flush: true,
        );
      }
    } catch (_) {}

    if (!stalled) return;

    await ProjectBuildFastPath.recordIosTerminalSuccess(
      projectRoot: projectRoot,
      bundleId: bundleId,
      deviceId: deviceId,
      devicectlStallEvent: true,
      countAsSuccess: false,
    );
  }

  static int? _parseInstallSec(String log) {
    final RegExp re = RegExp(r'설치 시간 기록:\s*(\d+)s');
    final Match? m = re.firstMatch(log);
    if (m != null) return int.tryParse(m.group(1)!);
    final RegExp re2 = RegExp(r'"install_sec"\s*:\s*(\d+)');
    final Match? m2 = re2.firstMatch(log);
    return m2 != null ? int.tryParse(m2.group(1)!) : null;
  }

  static String? _parseInstallMethod(String log) {
    if (log.contains('ios-deploy InstallComplete') ||
        log.contains('ios_deploy_preferred') ||
        log.contains('ios_deploy_stall_switch') ||
        log.contains('ios_deploy_fallback')) {
      return 'ios_deploy';
    }
    if (log.contains('App installed:') ||
        log.contains('installed bundle id (per devicectl):')) {
      return 'devicectl';
    }
    return null;
  }

  /// Extra bash vars spliced into [ProjectBuildFastPath.bashEmbedBlock].
  static String bashVarsFromProfile(
    BuildFastPathProfile? profile, {
    required int stallSwitchSec,
    required bool preferIosDeploy,
  }) {
    return '''
DF_IR_PREFER_IOS_DEPLOY=${preferIosDeploy ? '1' : '0'}
DF_IR_STALL_SWITCH_SEC=$stallSwitchSec
DF_IR_IOS_DEPLOY_SEC=${profile?.lastIosDeployInstallSec ?? 0}
DF_IR_DEVICectl_SEC=${profile?.lastDevicectlInstallSec ?? 0}
DF_IR_STALL_COUNT=${profile?.devicectlStallCount ?? 0}
''';
  }

  /// Install pipeline: prefer remembered route + mid-flight stall → ios-deploy.
  ///
  /// Always embeds [TerminalPhaseProgress] — native scripts may omit preserve
  /// helpers (default off) but still call `_df_progress_emit` during install.
  static String get bashHelperSnippet =>
      TerminalPhaseProgress.bashHelperBlock() +
      r'''
_df_install_log_shows_success() {
  /usr/bin/grep -qE 'App installed:|InstallComplete|installed bundle id' "$DF_INSTALL_LOG" 2>/dev/null \
    || /usr/bin/grep -q 'ios-deploy InstallComplete' "$DF_INSTALL_LOG" 2>/dev/null
}
_df_install_log_shows_progress() {
  _df_install_log_shows_success && return 0
  /usr/bin/grep -qE 'uploading|Copying|Sent |percent|Installing' "$DF_INSTALL_LOG" 2>/dev/null
}
_df_run_devicectl_install_with_stall_guard() {
  local _app="$1"
  local _timeout="${DELETEFIX_INSTALL_TIMEOUT:-420}"
  local _stall="${DELETEFIX_INSTALL_STALL_SEC:-${DF_IR_STALL_SWITCH_SEC:-60}}"
  _df_progress_emit 82 "iPhone 설치 시작" "devicectl"
  echo "▌ Delete Fix · install-route · devicectl (제한 ${_timeout}s · ${_stall}s 무진행 시 ios-deploy)"
  DF_INSTALL_ELAPSED=0
  : > "$DF_INSTALL_LOG"
  xcrun devicectl device install app --device "$DF_DEVICE_ID" "$_app" >>"$DF_INSTALL_LOG" 2>&1 &
  local _pid=$!
  local _elapsed=0
  local _last_log_size=0
  local _stall_ticks=0
  while kill -0 "$_pid" 2>/dev/null; do
    _df_progress_within_phase install "$_elapsed" "$_timeout" "iPhone 설치 중" "devicectl"
    /bin/sleep 10
    _elapsed=$((_elapsed + 10))
    if _df_install_log_shows_success; then
      wait "$_pid" 2>/dev/null || true
      DF_INSTALL_ELAPSED=$_elapsed
      DF_INSTALL_METHOD="devicectl"
      return 0
    fi
    local _sz
    _sz="$(/usr/bin/wc -c < "$DF_INSTALL_LOG" 2>/dev/null | tr -d ' ')"
    [ -z "$_sz" ] && _sz=0
    if [ "$_sz" -le "$_last_log_size" ]; then
      _stall_ticks=$((_stall_ticks + 1))
    else
      _stall_ticks=0
      _last_log_size=$_sz
    fi
    if [ "$_elapsed" -ge "$_stall" ]; then
      if _df_install_log_looks_like_ddi_stall_or_timeout || \
         { [ "$_stall_ticks" -ge 2 ] && ! _df_install_log_shows_progress; }; then
        echo "▌ Delete Fix self-heal · install-route: devicectl 진행 없음 (${_elapsed}s) → ios-deploy"
        kill -TERM "$_pid" 2>/dev/null || true
        /bin/sleep 1
        kill -9 "$_pid" 2>/dev/null || true
        wait "$_pid" 2>/dev/null || true
        DF_INSTALL_ELAPSED=$_elapsed
        DF_INSTALL_METHOD="ios_deploy_stall_switch"
        return 124
      fi
    fi
    if [ "$_elapsed" -ge "$_timeout" ]; then
      echo "▌ Delete Fix self-heal: 설치 시간 초과 (${_timeout}s)"
      kill -TERM "$_pid" 2>/dev/null || true
      /bin/sleep 1
      kill -9 "$_pid" 2>/dev/null || true
      wait "$_pid" 2>/dev/null || true
      DF_INSTALL_ELAPSED=$_elapsed
      return 124
    fi
  done
  wait "$_pid"
  local _rc=$?
  DF_INSTALL_ELAPSED=$_elapsed
  if [ "$_rc" -eq 0 ]; then
    DF_INSTALL_METHOD="devicectl"
  fi
  return "$_rc"
}
_df_install_route_execute() {
  local _app="$1"
  local _t="${DELETEFIX_INSTALL_TIMEOUT:-420}"
  local _lock_dir="${HOME}/Library/Caches/dev.rogan.deletefix/install-locks"
  local _lock_key
  _lock_key="$(printf '%s' "${DF_DEVICE_ID:-iphone}" | /usr/bin/tr -cd '[:alnum:]')"
  local _lock_file="$_lock_dir/$_lock_key.lock"
  local _lock_wait=0
  /bin/mkdir -p "$_lock_dir" 2>/dev/null || true
  echo "▌ Delete Fix · iPhone 설치 슬롯 대기 (기기별 직렬 처리)"
  until /usr/bin/shlock -f "$_lock_file" -p "$$"; do
    if [ "$_lock_wait" -ge "${DELETEFIX_INSTALL_LOCK_TIMEOUT:-1800}" ]; then
      echo "✗ 같은 iPhone의 다른 설치가 끝나지 않아 대기 제한을 넘겼어요."
      return 75
    fi
    /bin/sleep 2
    _lock_wait=$((_lock_wait + 2))
  done
  _df_release_install_lock() { /bin/rm -f "$_lock_file" 2>/dev/null || true; }
  local _rc
  # Catch nonzero installer exits before errexit can strand the device lock.
  if _df_install_route_locked "$_app" "$_t"; then _rc=0; else _rc=$?; fi
  _df_release_install_lock
  return "$_rc"
}
_df_install_route_locked() {
  local _app="$1" _t="$2"
  if [ "$_t" -lt 180 ] 2>/dev/null; then
    echo "▌ Delete Fix self-heal · 설치 제한 ${_t}s → 300s (이전 빠른 설치 기록 무시)"
    export DELETEFIX_INSTALL_TIMEOUT=300
  fi
  DF_INSTALL_METHOD=""
  DF_INSTALL_EXIT=1
  if [ "${DF_IR_PREFER_IOS_DEPLOY:-0}" = "1" ]; then
    echo "▌ Delete Fix install-route · 이 프로젝트는 ios-deploy가 더 빨랐음 (기록 #${DF_FP_SUCCESS_COUNT:-0} · stall ${DF_IR_STALL_COUNT:-0}회)"
    if _df_try_ios_deploy_install "$_app"; then
      DF_INSTALL_EXIT=0
      DF_INSTALL_METHOD="ios_deploy_preferred"
      DF_INSTALL_ELAPSED=${DF_INSTALL_ELAPSED:-0}
      _df_release_install_lock
      return 0
    fi
    echo "▌ ios-deploy 우선 실패 — devicectl 시도"
  fi
  echo "▌ Delete Fix · iPhone 설치 (CoreDevice 터널 워밍업)"
  _df_warm_coredevice_tunnel || true
  echo "▌ devicectl 설치"
  _df_run_devicectl_install_with_stall_guard "$_app"
  DF_INSTALL_EXIT=$?
  if [ "$DF_INSTALL_EXIT" -eq 124 ] && [ "${DF_INSTALL_METHOD:-}" = "ios_deploy_stall_switch" ]; then
    _df_try_ios_deploy_install "$_app"
    DF_INSTALL_EXIT=$?
    [ "$DF_INSTALL_EXIT" -eq 0 ] && DF_INSTALL_METHOD="ios_deploy_stall_switch"
  elif [ "$DF_INSTALL_EXIT" -ne 0 ] || ! _df_install_log_shows_success; then
    _df_install_ios_deploy_fallback_if_needed "$_app"
    DF_INSTALL_EXIT=$?
    if [ "$DF_INSTALL_EXIT" -eq 0 ] && [ -z "${DF_INSTALL_METHOD:-}" ]; then
      DF_INSTALL_METHOD="ios_deploy_fallback"
    fi
  fi
  local _target="${DF_TARGET_BUNDLE:-${DF_LAUNCH_BUNDLE:-}}"
  if [ -n "$_target" ]; then
    if [ "${DF_INSTALL_EXIT:-1}" -eq 0 ] && ! _df_bundle_installed_on_device "$_target"; then
      echo "▌ Delete Fix self-heal · 설치 성공 로그인데 기기에 앱 없음 — ios-deploy 재시도"
      _df_try_ios_deploy_install "$_app"
      DF_INSTALL_EXIT=$?
      [ "$DF_INSTALL_EXIT" -eq 0 ] && DF_INSTALL_METHOD="${DF_INSTALL_METHOD:-ios_deploy_verify_retry}"
    elif [ "${DF_INSTALL_EXIT:-1}" -ne 0 ]; then
      echo "▌ Delete Fix self-heal · 설치 실패 — 최종 ios-deploy 시도 (앱 반드시 깔기)"
      _df_try_ios_deploy_install "$_app"
      DF_INSTALL_EXIT=$?
      if [ "$DF_INSTALL_EXIT" -eq 0 ] || _df_bundle_installed_on_device "$_target"; then
        DF_INSTALL_EXIT=0
        DF_INSTALL_METHOD="${DF_INSTALL_METHOD:-ios_deploy_final_ensure}"
      fi
    fi
  fi
  _df_release_install_lock
  return "$DF_INSTALL_EXIT"
}
_df_record_install_route_json() {
  local _sec="${DF_INSTALL_ELAPSED:-0}"
  local _method="${DF_INSTALL_METHOD:-devicectl}"
  local _log_dir="${DELETEFIX_CANONICAL_ROOT:-.}/runtime/logs"
  mkdir -p "$_log_dir" 2>/dev/null || true
  printf '{"install_sec":%d,"method":"%s","at":"%s","source":"install_route"}\n' \
    "$_sec" "$_method" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    > "$_log_dir/iphone_last_install.json" 2>/dev/null || true
  echo "▌ Delete Fix · install-route 기록: ${_method} · ${_sec}s → 다음 빌드 경로 자동 선택"
}
''';
}
