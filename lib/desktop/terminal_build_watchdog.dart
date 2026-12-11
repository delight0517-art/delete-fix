import 'dart:io';

import 'terminal_preamble_self_heal.dart';
import 'terminal_phase_progress.dart';

/// Bash watchdog helpers for generated Terminal build scripts.
///
/// Detects **true** hangs (no log output and no compile CPU) vs **quiet but
/// healthy** Release Swift compiles (`CompileSwift` with little stdout).
abstract final class TerminalBuildWatchdog {
  TerminalBuildWatchdog._();

  /// No log + compile CPU under ~3% for this long → kill (default 15 min).
  static const int defaultIdleNoCpuSeconds = 900;

  /// No log for this long even with active CPU → compiler hang (default 40 min).
  static const int defaultIdleHardSeconds = 2400;

  /// First reassurance line during a quiet compile (default 45 s).
  static const int defaultFirstHeartbeatSeconds = 45;

  /// Repeat heartbeat during long quiet phases (default 60 s).
  static const int defaultHeartbeatSeconds = 60;

  /// Monitor poll interval (default 15 s).
  static const int defaultTickSeconds = 15;

  /// Exit code when the watchdog kills a stuck build (GNU `timeout` style).
  static const int exitHangKilled = 124;

  /// Embeddable bash functions — inject once per generated `.sh`.
  static String bashHelperBlock({
    int idleNoCpuSeconds = defaultIdleNoCpuSeconds,
    int idleHardSeconds = defaultIdleHardSeconds,
    int firstHeartbeatSeconds = defaultFirstHeartbeatSeconds,
    int heartbeatSeconds = defaultHeartbeatSeconds,
    int tickSeconds = defaultTickSeconds,
  }) =>
      '''
# === Delete Fix · Terminal build watchdog (output idle + CPU liveness) ===
DELETEFIX_WATCHDOG_IDLE_NO_CPU=$idleNoCpuSeconds
DELETEFIX_WATCHDOG_IDLE_HARD=$idleHardSeconds
DELETEFIX_WATCHDOG_FIRST_HB=$firstHeartbeatSeconds
DELETEFIX_WATCHDOG_HEARTBEAT=$heartbeatSeconds
DELETEFIX_WATCHDOG_TICK=$tickSeconds

_df_watchdog_mac_compile_cpu() {
  /bin/ps -eo pcpu=,comm= 2>/dev/null | /usr/bin/awk '
    BEGIN { s = 0 }
    tolower(\$2) ~ /swift-frontend|swift|xcodebuild|clang|ld/ { s += \$1 }
    END { printf "%.0f", s + 0.5 }'
}

_df_watchdog_scoped_compile_cpu() {
  local _needle="\${1:-}"
  [ -n "\$_needle" ] || { printf '0'; return; }
  /bin/ps -eo pid=,pcpu=,args= 2>/dev/null | /usr/bin/awk -v n="\$_needle" '
    BEGIN { s = 0 }
    index(\$0, n) > 0 && tolower(\$0) ~ /xcodebuild|swift-frontend|swift|clang|ld/ { s += \$1 }
    END { printf "%.0f", s + 0.5 }'
}

_df_watchdog_scope_counts() {
  local _needle="\${1:-}"
  local _xc=0 _sf=0
  [ -n "\$_needle" ] || { echo "0 0"; return; }
  _xc=\$(/usr/bin/pgrep -lf xcodebuild 2>/dev/null | /usr/bin/grep -Fc "\$_needle" || echo 0)
  _sf=\$(/usr/bin/pgrep -lf swift-frontend 2>/dev/null | /usr/bin/grep -Fc "\$_needle" || echo 0)
  echo "\$_xc \$_sf"
}

_df_watchdog_print_heartbeat() {
  local _label="\$1" _needle="\$2" _silent="\$3" _phase="\$4"
  local _mac _scoped _xc _sf _load1
  _mac=\$(_df_watchdog_mac_compile_cpu)
  _scoped=\$(_df_watchdog_scoped_compile_cpu "\$_needle")
  read -r _xc _sf <<< "\$(_df_watchdog_scope_counts "\$_needle")"
  _load1=\$(/usr/sbin/sysctl -n vm.loadavg 2>/dev/null | /usr/bin/awk '{print \$2}' || echo "?")
  echo "▌ Delete Fix watchdog · \$_label · \$_phase (로그 \${_silent}초 없음)"
  echo "▌   이 Terminal 빌드: xcodebuild×\${_xc} swift-frontend×\${_sf} · 이 작업 CPU \${_scoped}%"
  echo "▌   Mac 전체 컴파일 합계: \${_mac}% · load(1분) \${_load1} · 다른 Xcode/Flutter 빌드면 합계가 더 클 수 있음"
  if [ "\${_scoped:-0}" -ge 20 ] || [ "\${_xc}" -gt 0 ] || [ "\${_sf}" -gt 0 ]; then
    echo "▌   → 이 작업이 돌고 있음 (멈춤 아님). Release·WMO는 출력이 잠잠할 수 있어요."
  elif [ "\${_mac:-0}" -ge 10 ]; then
    echo "▌   → Mac 어딘가에서 컴파일 중이나, 이 빌드 경로와 안 맞을 수 있음 — 활동 모니터에서 swift-frontend 확인"
  else
    echo "▌   → 컴파일 CPU 거의 없음 — 곧 hang 자동 중단 대상일 수 있음"
  fi
}

_df_watchdog_dd_touched() {
  local _needle="\${1:-}"
  [ -n "\$_needle" ] || return 1
  [ -d "\$_needle" ] || return 1
  /usr/bin/find "\$_needle" \\( -name '*.o' -o -name '*.pcm' -o -name '*.swiftmodule' \\) \\
    -mmin -0.1 2>/dev/null | /usr/bin/head -1 | /usr/bin/grep -q .
}

_df_watchdog_compile_active() {
  local _needle="\${1:-}"
  local _scoped
  _scoped=\$(_df_watchdog_scoped_compile_cpu "\$_needle")
  [ "\${_scoped:-0}" -ge 3 ] && return 0
  if [ -n "\$_needle" ]; then
    if _df_watchdog_dd_touched "\$_needle"; then return 0; fi
    /usr/bin/pgrep -lf 'swift-frontend|xcodebuild|clang' 2>/dev/null | /usr/bin/grep -Fq "\$_needle" && return 0
  fi
  [ "\$(_df_watchdog_mac_compile_cpu)" -ge 15 ] && return 0
  /usr/bin/pgrep -x swift-frontend >/dev/null 2>&1 && return 0
  /usr/bin/pgrep -x xcodebuild >/dev/null 2>&1 && return 0
  return 1
}

_df_watchdog_kill_build_procs() {
  echo "▌ Delete Fix watchdog · 현재 Terminal 빌드 프로세스 트리 정리 중…"
  _df_watchdog_stop_process_tree "\$1" 2
}

_df_watchdog_collect_process_tree() {
  local _root="\$1" _expected_parent="\${2:-}" _child _record _parent _start _month _day _time _year _command
  _record=\$(/usr/bin/ps -p "\$_root" -o ppid=,lstart=,command= 2>/dev/null) || return
  read -r _parent _start _month _day _time _year _command <<< "\$_record"
  [ -n "\$_parent" ] || return
  if [ -n "\$_expected_parent" ] && [ "\$_parent" != "\$_expected_parent" ]; then return; fi
  while IFS= read -r _child; do
    [ -n "\$_child" ] || continue
    _df_watchdog_collect_process_tree "\$_child" "\$_root"
  done < <(/usr/bin/pgrep -P "\$_root" 2>/dev/null || true)
  DF_WATCHDOG_TREE+=("\$_root")
  DF_WATCHDOG_IDENTITIES+=("\$_start \$_month \$_day \$_time \$_year \$_command")
}

_df_watchdog_process_matches() {
  local _pid="\$1" _expected="\$2" _record _parent _start _month _day _time _year _command
  _record=\$(/usr/bin/ps -p "\$_pid" -o ppid=,lstart=,command= 2>/dev/null) || return 1
  read -r _parent _start _month _day _time _year _command <<< "\$_record"
  [ "\$_start \$_month \$_day \$_time \$_year \$_command" = "\$_expected" ]
}

_df_watchdog_stop_process_tree() {
  local _root="\$1" _grace="\${2:-2}" _pid _remaining _index
  local -a DF_WATCHDOG_TREE=() DF_WATCHDOG_IDENTITIES=()
  _df_watchdog_collect_process_tree "\$_root"
  for _index in "\${!DF_WATCHDOG_TREE[@]}"; do
    _pid="\${DF_WATCHDOG_TREE[\$_index]}"
    if _df_watchdog_process_matches "\$_pid" "\${DF_WATCHDOG_IDENTITIES[\$_index]}"; then
      /bin/kill -TERM "\$_pid" 2>/dev/null || true
    fi
  done
  _remaining="\$_grace"
  while [ "\$_remaining" -gt 0 ]; do
    local _alive=0
    for _index in "\${!DF_WATCHDOG_TREE[@]}"; do
      _pid="\${DF_WATCHDOG_TREE[\$_index]}"
      if _df_watchdog_process_matches "\$_pid" "\${DF_WATCHDOG_IDENTITIES[\$_index]}"; then _alive=1; fi
    done
    [ "\$_alive" -eq 1 ] || break
    /bin/sleep 1
    \$_remaining=\$((\$_remaining - 1))
  done
  for _index in "\${!DF_WATCHDOG_TREE[@]}"; do
    _pid="\${DF_WATCHDOG_TREE[\$_index]}"
    if _df_watchdog_process_matches "\$_pid" "\${DF_WATCHDOG_IDENTITIES[\$_index]}"; then
      echo "▌ 정상 종료에 응답하지 않은 해당 작업 PID \$_pid 에만 SIGKILL을 보냅니다."
      /bin/kill -KILL "\$_pid" 2>/dev/null || true
    fi
  done
}

# Usage: df_run_with_build_watchdog LABEL LIVENESS_NEEDLE LOG_FILE -- command...
# LIVENESS_NEEDLE = project root or DerivedData run dir (comma/space paths OK).
df_run_with_build_watchdog() {
  local _label="\$1" _needle="\$2" _log="\$3"
  shift 3
  [ "\$1" = "--" ] && shift
  local _idle_nc="\${DELETEFIX_WATCHDOG_IDLE_NO_CPU:-$idleNoCpuSeconds}"
  local _idle_hard="\${DELETEFIX_WATCHDOG_IDLE_HARD:-$idleHardSeconds}"
  local _first_hb="\${DELETEFIX_WATCHDOG_FIRST_HB:-$firstHeartbeatSeconds}"
  local _hb="\${DELETEFIX_WATCHDOG_HEARTBEAT:-$heartbeatSeconds}"
  local _tick="\${DELETEFIX_WATCHDOG_TICK:-$tickSeconds}"
  if [ -n "\${DELETEFIX_CANCEL_FILE:-}" ]; then _tick=2; fi
  if [ "\${DELETEFIX_WATCHDOG_APPEND:-0}" = "1" ]; then
    /usr/bin/touch "\$_log"
  else
    : > "\$_log"
  fi
  "\$@" > >(/usr/bin/tee -a "\$_log") 2>&1 &
  local _pid=\$!
  local _last_out _last_hb _now _mtime _silent _did_first
  _last_out=\$(/bin/date +%s)
  _last_hb=0
  _did_first=0
  while /bin/kill -0 "\$_pid" 2>/dev/null; do
    /bin/sleep "\$_tick"
    if [ -n "\${DELETEFIX_CANCEL_FILE:-}" ] && [ -e "\$DELETEFIX_CANCEL_FILE" ]; then
      echo "▌ Delete Fix · 취소 신호 수신 — 빌드 중인 Terminal 작업만 정상 종료합니다."
      _df_watchdog_stop_process_tree "\$_pid" 8
      wait "\$_pid" 2>/dev/null || true
      return 130
    fi
    _now=\$(/bin/date +%s)
    _mtime=\$(/usr/bin/stat -f %m "\$_log" 2>/dev/null || echo "\$_last_out")
    if [ "\$_mtime" -gt "\$_last_out" ]; then _last_out=\$_mtime; fi
    _silent=\$((_now - _last_out))
    if [ "\$_did_first" -eq 0 ] && [ "\$_silent" -ge "\$_first_hb" ]; then
      _did_first=1
      _last_hb=\$_now
      _df_watchdog_print_heartbeat "\$_label" "\$_needle" "\$_silent" "Swift 컴파일 진행 중"
    elif [ "\$_silent" -ge "\$_hb" ] && [ \$((_now - _last_hb)) -ge "\$_hb" ]; then
      _last_hb=\$_now
      _df_watchdog_print_heartbeat "\$_label" "\$_needle" "\$_silent" "조용한 구간"
    fi
    if [ "\$_silent" -ge "\$_idle_nc" ] && ! _df_watchdog_compile_active "\$_needle"; then
      echo ""
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      echo "▌ Delete Fix watchdog · hang 감지 (\${_silent}초 출력 없음 + 이 빌드 컴파일 CPU 거의 없음)"
      echo "▌ \$_label — 빌드를 중단하고 꼬인 프로세스를 정리합니다"
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      _df_watchdog_kill_build_procs "\$_pid"
      wait "\$_pid" 2>/dev/null || true
      echo "▌ 다음: 활동 모니터에서 swift-frontend 확인 후 「Terminal에서 빌드」 재실행"
      return $exitHangKilled
    fi
    if [ "\$_silent" -ge "\$_idle_hard" ]; then
      echo ""
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      echo "▌ Delete Fix watchdog · 컴파일러 hang 의심 (\${_silent}초 출력 없음, CPU는 동작 중)"
      echo "▌ \$_label — 강제 종료합니다 (Swift 타입 체크 무한 대기 등)"
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      _df_watchdog_kill_build_procs "\$_pid"
      wait "\$_pid" 2>/dev/null || true
      return $exitHangKilled
    fi
  done
  wait "\$_pid"
  return \$?
}
# === end Terminal build watchdog ===
''';

  /// Runs a shell function under the watchdog (preferred over [invokeBashC]).
  static String invokeFunction({
    required String label,
    required String livenessNeedleShellQuoted,
    required String logShellExpr,
    required String functionName,
    bool appendLog = false,
  }) {
    final String append =
        appendLog ? 'DELETEFIX_WATCHDOG_APPEND=1 ' : '';
    return '${append}df_run_with_build_watchdog '
        '${_shellQuote(label)} $livenessNeedleShellQuoted $logShellExpr -- '
        '$functionName';
  }

  /// Runs [commandShellQuoted] (`bash -c` argument) under the watchdog.
  static String invokeBashC({
    required String label,
    required String livenessNeedleShellQuoted,
    required String logShellExpr,
    required String commandShellQuoted,
    bool appendLog = false,
  }) {
    final String append =
        appendLog ? 'DELETEFIX_WATCHDOG_APPEND=1 ' : '';
    return '${append}df_run_with_build_watchdog '
        '${_shellQuote(label)} $livenessNeedleShellQuoted $logShellExpr -- '
        'bash -c $commandShellQuoted';
  }

  static String _shellQuote(String s) =>
      "'${s.replaceAll("'", "'\\''")}'";

  /// macOS has no `/bin/wait` binary — `wait` is a shell builtin. Older
  /// generator output used `/bin/wait` and failed *after* `BUILD SUCCEEDED`.
  ///
  /// Stale post-build verify used `"${DF_TARGET_BUNDLE:-'…'}"` which kept
  /// literal single quotes in the target string and falsely failed install.
  static const String _bundleQuoteStripMarker =
      'target 번들 ID 쉘 따옴표 아티팩트 제거';

  static String sanitizeKnownShellMistakes(String script) {
    var out = TerminalPreambleSelfHeal.applyGeneratorSanitize(script);
    out = _fixQuotedDfTargetBundleDefault(out);
    out = _injectPostBuildBundleQuoteStrip(out);
    out = _upgradeLegacyBundleCompareBlock(out);
    out = _fixCodesignPipefailInstallAbort(out);
    out = _fixOrphanFiSignatureInstallRecovery(out);
    out = _fixInstalledBuildProbeStdout(out);
    out = _fixUnboundedPreserveAppDataCopy(out);
    out = _fixMissingProgressEmitHelper(out);
    out = _fixProgressWithinPhaseMaxGuard(out);
    out = _fixDevicectlListJsonStdoutLeak(out);
    out = _fixTightInstallTimeout(out);
    out = _fixParallelizeTargetsYes(out);
    return out;
  }

  /// Xcode 16+ treats `YES` after `-parallelizeTargets` as a build action → exit 65.
  static String _fixParallelizeTargetsYes(String script) {
    if (!script.contains('-parallelizeTargets YES')) return script;
    return script
        .replaceAll('-parallelizeTargets YES ', '-parallelizeTargets ')
        .replaceAll('-parallelizeTargets YES"', '-parallelizeTargets"')
        .replaceAll("-parallelizeTargets YES'", "-parallelizeTargets'")
        .replaceAll('-parallelizeTargets YES\n', '-parallelizeTargets\n');
  }

  /// Stale `_df_progress_within_phase` used `[ "$_max" -le 0 ]` which fails on
  /// empty `_max` → division by zero during install progress ticks.
  static String _fixProgressWithinPhaseMaxGuard(String script) {
    if (!script.contains('_df_progress_within_phase')) return script;
    const String hardened = r'''  _span=$((_end - _start))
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
  fi''';
    if (script.contains("_max=\"\${_max:-1}\"") &&
        script.contains("case \"\$_max\" in")) {
      return script;
    }
    return script.replaceAll(
      RegExp(
        r'  _span=\$\(\(_end - _start\)\)\n'
        r'  \[ "\$_max" -le 0 \] && _max=1\n'
        r'  _pct=\$\(\(_start \+ \(_elapsed \* _span\) / _max\)\)',
        multiLine: true,
      ),
      hardened,
    );
  }

  /// `devicectl list devices --json-output file` still prints a text table on
  /// stdout — breaks `udid="$(_df_ios_udid_for_coredevice)"` capture.
  static String _fixDevicectlListJsonStdoutLeak(String script) {
    if (!script.contains('devicectl list devices --json-output')) {
      return script;
    }
    var out = script.replaceAll(
      'xcrun devicectl list devices --json-output "\$_out" 2>/dev/null',
      'xcrun devicectl list devices --json-output "\$_out" >/dev/null 2>/dev/null',
    );
    if (!out.contains('_df_sanitize_ios_hardware_udid')) {
      out = out.replaceFirst(
        '_df_ios_udid_for_coredevice() {',
        r'''_df_sanitize_ios_hardware_udid() {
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
_df_ios_udid_for_coredevice() {''',
      );
      out = out.replaceFirst(
        RegExp(
          r'  if \[ "\$_py_rc" -eq 0 \] && \[ -n "\$_udid" \]; then\n'
          r"    printf '%s' "
          r'"\$_udid"\n'
          r'    return 0\n'
          r'  fi',
          multiLine: true,
        ),
        r'''  if [ "$_py_rc" -eq 0 ] && [ -n "$_udid" ]; then
    local _clean
    _clean="$(_df_sanitize_ios_hardware_udid "$_udid")"
    if [ -n "$_clean" ]; then
      if [ "$_clean" != "$_udid" ]; then
        echo "▌ Delete Fix self-heal · ios-deploy UDID 정리 (devicectl 표 출력 혼입 제거)" >&2
      fi
      printf '%s' "$_clean"
      return 0
    fi
  fi''',
      );
    }
    return out;
  }

  /// Stale scripts exported `DELETEFIX_INSTALL_TIMEOUT=90` after a 10s upgrade install.
  static String _fixTightInstallTimeout(String script) {
    final RegExp re = RegExp(r'export DELETEFIX_INSTALL_TIMEOUT=(\d+)');
    if (!re.hasMatch(script)) return script;
    return script.replaceAllMapped(re, (Match m) {
      final int v = int.tryParse(m.group(1)!) ?? 420;
      if (v >= 180) return m.group(0)!;
      return 'export DELETEFIX_INSTALL_TIMEOUT=300';
    });
  }

  /// Stale native scripts called `_df_progress_emit` from install-route helpers
  /// but omitted [TerminalPhaseProgress] when preserve backup was off (exit 127).
  static String _fixMissingProgressEmitHelper(String script) {
    if (TerminalPhaseProgress.scriptDefinesProgressHelpers(script)) {
      return script;
    }
    if (!TerminalPhaseProgress.scriptCallsProgressEmit(script)) return script;
    const List<String> anchors = <String>[
      '_df_run_devicectl_install_with_stall_guard',
      '_df_install_route_execute',
      'devicectl device install app',
    ];
    for (final String anchor in anchors) {
      final int idx = script.indexOf(anchor);
      if (idx < 0) continue;
      return '${script.substring(0, idx)}'
          '${TerminalPhaseProgress.bashHelperBlock()}'
          '${script.substring(idx)}';
    }
    return '${TerminalPhaseProgress.bashHelperBlock()}$script';
  }

  /// Stale preserve helpers called `devicectl device copy from` without a wall-clock
  /// bound — large app containers could hang forever before install.
  static String _fixUnboundedPreserveAppDataCopy(String script) {
    if (script.contains('_df_preserve_run_bounded')) return script;
    if (!script.contains('devicectl device copy from --device "\$DF_PRESERVE_DEV"')) {
      return script;
    }
    const String boundedHelper = r'''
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
    if [ "$_elapsed" -ge 15 ] && [ $((_elapsed % 15)) -eq 0 ]; then
      echo "▌   … ${_label} 진행 중 (${_elapsed}s / 최대 ${_timeout}s)"
    fi
  done
  wait "$_pid"
}
''';
    var out = script.replaceFirst(
      '_df_preserve_backup() {',
      '${boundedHelper.trim()}\n_df_preserve_backup() {',
    );
    out = out.replaceFirst(
      r'''  if xcrun devicectl device copy from --device "$DF_PRESERVE_DEV" \
       --domain-type appDataContainer --domain-identifier "$DF_PRESERVE_BUNDLE" \
       --source . --destination "$DF_PRESERVE_DIR" >/dev/null 2>&1; then''',
      r'''  if _df_preserve_run_bounded "앱 데이터 백업" \
       xcrun devicectl device copy from --device "$DF_PRESERVE_DEV" \
       --domain-type appDataContainer --domain-identifier "$DF_PRESERVE_BUNDLE" \
       --source . --destination "$DF_PRESERVE_DIR" >/dev/null 2>&1; then''',
    );
    out = out.replaceFirst(
      '▌   (백업 불가: 앱 미설치이거나 개발 서명이 아님 — 신규 설치로 진행)',
      '▌   (백업 불가: 앱 미설치·개발 서명 아님·시간 초과 — 신규 설치로 진행)',
    );
    return out;
  }

  /// Stale probe: devicectl human table on stdout polluted build version reads.
  static String _fixInstalledBuildProbeStdout(String script) {
    if (script.contains(r'--json-output "$_tmp" >/dev/null 2>/dev/null')) {
      return script;
    }
    return script.replaceAll(
      r'--json-output "$_tmp" 2>/dev/null',
      r'--json-output "$_tmp" >/dev/null 2>/dev/null',
    );
  }

  /// Generator bug (≤2606161313): signature recovery lost opening `if` → orphan `fi`.
  static String _fixOrphanFiSignatureInstallRecovery(String script) {
    const String brokenSigRecovery = r'''  _df_preserve_restore
fi
  _df_ios_signature_install_recovery''';
    const String fixedSigRecovery = r'''  _df_preserve_restore
fi
if [ "$DF_INSTALL_EXIT" -ne 0 ] && _df_install_log_looks_like_invalid_signature; then
  _df_ios_signature_install_recovery''';
    if (script.contains(brokenSigRecovery) &&
        !script.contains('_df_install_log_looks_like_invalid_signature; then')) {
      return script.replaceFirst(brokenSigRecovery, fixedSigRecovery);
    }
    return script;
  }

  /// `"${DF_TARGET_BUNDLE:-'…'}"` kept literal `'` characters in the value.
  static String _fixQuotedDfTargetBundleDefault(String script) {
    var out = script.replaceAll(
      'DF_TARGET_BUNDLE="\${DF_TARGET_BUNDLE:-',
      'DF_TARGET_BUNDLE=\${DF_TARGET_BUNDLE:-',
    );
    out = out.replaceAllMapped(
      RegExp(r'''(\$\{DF_TARGET_BUNDLE:-'[^']+'\})"''', multiLine: true),
      (Match m) => m.group(1)!,
    );
    return out;
  }

  /// Runtime strip for stale scripts that still assign a quoted target.
  static String _injectPostBuildBundleQuoteStrip(String script) {
    if (script.contains(_bundleQuoteStripMarker)) return script;
    if (!script.contains('# === Delete Fix · post-build bundle-ID verification ===')) {
      return script;
    }
    const String strip = r'''case "$DF_TARGET_BUNDLE" in
  \'*\')
    echo "▌ Delete Fix self-heal: target 번들 ID 쉘 따옴표 아티팩트 제거"
    DF_TARGET_BUNDLE=${DF_TARGET_BUNDLE#\'}
    DF_TARGET_BUNDLE=${DF_TARGET_BUNDLE%\'}
    ;;
esac
''';
    final RegExp assign = RegExp(
      r'^DF_TARGET_BUNDLE=.*$',
      multiLine: true,
    );
    if (!assign.hasMatch(script)) return script;
    return script.replaceFirstMapped(
      assign,
      (Match m) => '${m.group(0)!}\n$strip',
    );
  }

  /// Old verify blocks aborted on quote artifact; upgrade compare in-place.
  static String _upgradeLegacyBundleCompareBlock(String script) {
    if (script.contains('_df_cmp_target')) return script;
    if (!script.contains('FAIL: built bundle (')) return script;

    const String healing = r'''if [ "$DF_BUILT_BUNDLE" != "$DF_TARGET_BUNDLE" ]; then
  _df_cmp_target="$DF_TARGET_BUNDLE"
  case "$_df_cmp_target" in
    \'*\') _df_cmp_target=${_df_cmp_target#\'}; _df_cmp_target=${_df_cmp_target%\'} ;;
  esac
  if [ "$DF_BUILT_BUNDLE" = "$_df_cmp_target" ]; then
    echo "▌ Delete Fix self-heal: built 번들 ID 일치 (target 따옴표 아티팩트만 제거)"
    DF_TARGET_BUNDLE="$_df_cmp_target"
  else
    echo "FAIL: built bundle ($DF_BUILT_BUNDLE) != target ($DF_TARGET_BUNDLE)"
    echo "HINT: Flutter ignored the pbxproj patch. Likely causes:"
    echo "   · Xcode workspace has overriding xcconfig (Debug/Release.xcconfig)"
    echo "   · Build configuration uses \$(PRODUCT_BUNDLE_IDENTIFIER) from a different .xcconfig"
    echo "Aborting install/launch so the old sibling can't be launched by mistake."
    exit 1
  fi
fi''';

    final RegExp legacy = RegExp(
      r'if \[ "\$DF_BUILT_BUNDLE" != "\$DF_TARGET_BUNDLE" \]; then\n'
      r'  echo "FAIL: built bundle[^\n]*\n'
      r'(?:  echo[^\n]*\n)+'
      r'  exit 1\n'
      r'fi',
      multiLine: true,
    );
    if (!legacy.hasMatch(script)) return script;
    return script.replaceFirst(legacy, healing);
  }

  /// Stale `_df_codesign_identity_for_app` piped to `awk … exit` → SIGPIPE under
  /// `set -o pipefail`, aborting before devicectl install (silent after backup).
  static String _fixCodesignPipefailInstallAbort(String script) {
    if (script.contains('Pipefail-safe: never `codesign | awk')) return script;
    if (!script.contains('codesign -dvvv "\$_app" 2>&1 | /usr/bin/awk')) {
      return script;
    }
    var out = script.replaceFirst(
      RegExp(
        r'_df_codesign_identity_for_app\(\) \{\n'
        r'  local _app="\$1"\n'
        r'  \[ -d "\$_app" \] \|\| return 1\n'
        r'  /usr/bin/codesign -dvvv "\$_app" 2>&1 \| /usr/bin/awk[^\n]+\n'
        r'\}',
        multiLine: true,
      ),
      r'''_df_codesign_identity_for_app() {
  local _app="$1" _out _line
  [ -d "$_app" ] || return 0
  _out="$(/usr/bin/codesign -dvvv "$_app" 2>&1)" || true
  _line="$(printf '%s\n' "$_out" | /usr/bin/awk -F'= ' '/^Authority=/{print $2; exit}')"
  [ -n "$_line" ] && printf '%s' "$_line"
  return 0
}''',
    );
    out = out.replaceFirst(
      RegExp(
        r'_df_resign_embedded_frameworks\(\) \{\n'
        r'  local _app="\$1"\n'
        r'  \[ -d "\$_app" \] \|\| return 1\n'
        r'  local _id\n'
        r'  _id="\$\(_df_codesign_identity_for_app "\$_app"\)"\n'
        r'  if \[ -z "\$_id" \]; then\n'
        r'    echo "▌ Delete Fix self-heal: Runner 서명 identity를 찾지 못해 Frameworks resign 생략"\n'
        r'    return 1\n',
        multiLine: true,
      ),
      r'''_df_resign_embedded_frameworks() {
  local _app="$1"
  if [ ! -d "$_app" ]; then
    echo "▌ Delete Fix self-heal: Runner.app 없음 — Frameworks resign 생략 ($_app)"
    return 0
  fi
  local _id
  _id="$(_df_codesign_identity_for_app "$_app")"
  if [ -z "$_id" ]; then
    echo "▌ Delete Fix self-heal: Runner 서명 identity를 찾지 못해 Frameworks resign 생략"
    return 0
''',
    );
    if (!out.contains('devicectl device install app →')) {
      out = out.replaceFirst(
        '_df_preserve_backup\n_df_resign_embedded_frameworks',
        '_df_preserve_backup\n'
            'echo "▌ devicectl device install app → \$DF_DEVICE_ID"\n'
            '_df_resign_embedded_frameworks',
      );
    }
    return out;
  }

  /// Patches a cached `.sh` on disk when the user re-runs without regenerating.
  static Future<bool> healStaleScriptOnDisk(String scriptPath) async {
    final File f = File(scriptPath);
    if (!await f.exists()) return false;
    final String before = await f.readAsString();
    final String after = sanitizeKnownShellMistakes(before);
    if (after == before) return false;
    await f.writeAsString(after);
    return true;
  }

  /// Heals every `term_build_*.sh` / `iphone_build_*.sh` under Delete Fix cache.
  static Future<int> healAllCachedTerminalScripts({
    String? cacheDir,
  }) async {
    final String root =
        cacheDir ?? '${Platform.environment['HOME'] ?? '/tmp'}/Library/Caches/dev.rogan.deletefix';
    final Directory dir = Directory(root);
    if (!await dir.exists()) return 0;
    var healed = 0;
    await for (final FileSystemEntity e in dir.list()) {
      if (e is! File) continue;
      final String name = e.uri.pathSegments.last;
      if (!name.endsWith('.sh')) continue;
      if (!name.startsWith('term_build_') &&
          !name.startsWith('iphone_build_') &&
          !name.startsWith('term_flutter_build_')) {
        continue;
      }
      if (await healStaleScriptOnDisk(e.path)) healed++;
    }
    return healed;
  }
}
