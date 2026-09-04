/// Fixes **false-positive build-busy** waits that block Android Terminal installs.
///
/// Root causes:
/// - `_df_generic_build_busy` matched `pgrep term_apk_` including the **current**
///   `term_apk_*.sh`, so SOP 1 never reached the APK build.
/// - A **stale** `term_build_*.sh` shell can linger after iOS install/launch while
///   its `.log` is idle — Android must not wait 90s on a zombie Terminal tab.
abstract final class AndroidBuildBusyGuard {
  AndroidBuildBusyGuard._();

  static const String capability = 'android_build_busy_self_exclude';

  /// Bash helpers + capped wait (90s max, then force proceed).
  static String embedBlock({required String projectSlug}) {
    final String slug = projectSlug.replaceAll("'", "'\\''");
    return '''
DF_PROJECT_SLUG='$slug'
DF_SELF_PID=\$\$
DF_TERM_LOG_STALE_SEC=120

_df_term_script_log_stale() {
  local sh_path="\$1"
  local threshold="\${2:-\$DF_TERM_LOG_STALE_SEC}"
  local log_path="\${sh_path%.sh}.log"
  [ -f "\$log_path" ] || return 1
  local now mtime age
  now="\$(date +%s)"
  mtime="\$(stat -f %m "\$log_path" 2>/dev/null || stat -c %Y "\$log_path" 2>/dev/null || echo 0)"
  [ "\$mtime" -gt 0 ] || return 1
  age=\$((now - mtime))
  [ "\$age" -ge "\$threshold" ]
}

_df_busy_pgrep_other() {
  local pattern="\$1"
  local line pid sp
  while read -r line; do
    [ -n "\$line" ] || continue
    pid=\$(printf '%s' "\$line" | awk '{print \$1}')
    [ -n "\$pid" ] || continue
    [ "\$pid" = "\$DF_SELF_PID" ] && continue
    [ "\$pid" = "\$PPID" ] && continue
    printf '%s' "\$line" | grep -q "term_apk_\${DF_PROJECT_SLUG}" && continue
    case "\$pattern" in
      term_build_*|term_apk_*)
        sp="\$(printf '%s' "\$line" | awk '{print \$NF}')"
        if [[ "\$sp" == *.sh ]] && _df_term_script_log_stale "\$sp"; then
          echo "▌ Delete Fix self-heal: stale Terminal (\$(basename "\$sp")) — log idle ≥\${DF_TERM_LOG_STALE_SEC}s · Android 계속"
          continue
        fi
        ;;
    esac
    return 0
  done < <(pgrep -fl "\$pattern" 2>/dev/null || true)
  return 1
}

_df_real_external_build_busy() {
  _df_busy_pgrep_other "[f]lutter build" && return 0
  _df_busy_pgrep_other "[x]codebuild" && return 0
  _df_busy_pgrep_other "term_apk_" && return 0
  _df_busy_pgrep_other "term_build_" && return 0
  _df_busy_pgrep_other "devicectl device install" && return 0
  return 1
}

_df_print_busy_reason() {
  _df_busy_pgrep_other "[f]lutter build" && echo "   busy: flutter build (other session)"
  _df_busy_pgrep_other "[x]codebuild" && echo "   busy: xcodebuild (other session)"
  _df_busy_pgrep_other "term_apk_" && echo "   busy: other term_apk_ script"
  _df_busy_pgrep_other "term_build_" && echo "   busy: other term_build_ script"
  _df_busy_pgrep_other "devicectl device install" && echo "   busy: devicectl install"
}

_df_wait_build_idle() {
  local busy_script=""
  for s in "\$PROJECT_ROOT/../scripts/is-build-busy.sh" "\$PROJECT_ROOT/scripts/is-build-busy.sh"; do
    if [ -x "\$s" ]; then busy_script="\$s"; break; fi
  done
  local waited=0
  local cap=90
  while [ "\$waited" -lt "\$cap" ]; do
    local external_busy=false
    if _df_real_external_build_busy; then external_busy=true; fi
    local script_busy=false
    if [ -n "\$busy_script" ]; then
      local bout
      bout="\$(\"\$busy_script\" 2>&1 || true)"
      if "\$busy_script" >/dev/null 2>&1; then
        if printf '%s\\n' "\$bout" | grep -q 'jobStatus: running' \\
            && ! _df_real_external_build_busy; then
          echo "▌ Delete Fix self-heal: is-build-busy=jobStatus only (stale) — skip"
          script_busy=false
        else
          script_busy=true
          printf '%s\\n' "\$bout" | sed 's/^/   /'
        fi
      fi
    fi
    if [ "\$external_busy" = false ] && [ "\$script_busy" = false ]; then
      echo "▌ [SOP 1] 빌드 idle — APK 빌드·설치 계속"
      return 0
    fi
    echo "▌ Delete Fix self-heal: **실제** 다른 빌드 진행 중 — 15s 대기 (\$waited/\${cap}s) · 창 닫지 마세요"
    echo "▌ (\${cap}s 후 자동으로 Android APK 빌드·설치 **강행** — iOS Terminal이 멈춰 있으면 그 탭 종료해도 됨)"
    _df_print_busy_reason
    sleep 15
    waited=\$((waited + 15))
  done
  echo "▌ Delete Fix self-heal: busy \${cap}s 초과 — **Android 설치 강행**"
  return 0
}
_df_wait_build_idle
'''.trim();
  }
}
