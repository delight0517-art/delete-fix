import 'dart:io';

/// Post-install **alarm reliability** audit for Flutter alarm apps (RiseSync SOP).
///
/// After USB install, probes exact-alarm / notification permissions via adb and
/// prints Mac-side unit-test commands when alarm test files exist.
abstract final class AndroidAlarmReliabilityProbe {
  AndroidAlarmReliabilityProbe._();

  static const String capability = 'android_alarm_reliability_probe';

  static const List<String> _coreUnitTestRelPaths = <String>[
    'test/core/alarm_reliability_guards_test.dart',
    'test/core/chat_routing_test.dart',
    'test/services/alarm_scheduler_config_test.dart',
  ];

  /// True when `android/app/src/main/AndroidManifest.xml` declares alarm permissions.
  static Future<bool> projectDeclaresAlarmPermissions(String projectRoot) async {
    final File manifest =
        File('$projectRoot/android/app/src/main/AndroidManifest.xml');
    if (!await manifest.exists()) return false;
    final String content = await manifest.readAsString();
    return content.contains('SCHEDULE_EXACT_ALARM') ||
        content.contains('USE_EXACT_ALARM') ||
        content.contains('USE_FULL_SCREEN_INTENT');
  }

  /// Relative test paths that exist under [projectRoot].
  static Future<List<String>> discoverAlarmUnitTestPaths(
    String projectRoot,
  ) async {
    final List<String> found = <String>[];
    for (final String rel in _coreUnitTestRelPaths) {
      if (await File('$projectRoot/$rel').exists()) {
        found.add(rel);
      }
    }
    return found;
  }

  /// `[SOP 5]` — adb permission audit + Mac unit-test hint (Terminal embed).
  static String postInstallAuditBlock() {
    return '''
_df_audit_alarm_reliability() {
  local pkg="\${PACKAGE_ID:-}"
  if [ -z "\$pkg" ]; then
    return 0
  fi
  if [ ! -f android/app/src/main/AndroidManifest.xml ]; then
    return 0
  fi
  if ! grep -qE 'SCHEDULE_EXACT_ALARM|USE_EXACT_ALARM|USE_FULL_SCREEN_INTENT' \\
      android/app/src/main/AndroidManifest.xml 2>/dev/null; then
    return 0
  fi

  echo ""
  echo "━━━ Delete Fix · Android 알람 신뢰도 점검 (RiseSync build 59+ SOP) ━━━"
  ADB="\$(command -v adb || echo adb)"
  ADB_FLAGS=""
  if [ -n "\${ADB_SERIAL:-}" ]; then ADB_FLAGS="-s \$ADB_SERIAL"; fi

  VERSION_LINE=\$(\$ADB \$ADB_FLAGS shell dumpsys package "\$pkg" 2>/dev/null \\
    | grep -E 'versionName=|versionCode=' | head -2 | tr -d '\\r' || true)
  if [ -n "\$VERSION_LINE" ]; then
    echo ">> 설치된 빌드: \$VERSION_LINE"
  fi
  if [ -f "\$PROJECT_ROOT/../version.json" ] && command -v python3 >/dev/null 2>&1; then
    PARENT_VER=\$(PROJECT_ROOT="\$PROJECT_ROOT" python3 - <<'DF_VER_PY'
import json, pathlib, os
root = pathlib.Path(os.environ["PROJECT_ROOT"]).resolve().parent
vf = root / "version.json"
if vf.is_file():
    d = json.loads(vf.read_text(encoding="utf-8"))
    print(f"{d.get('appName','App')} v{d.get('version','?')} build {d.get('build','?')}")
DF_VER_PY
)
    if [ -n "\$PARENT_VER" ]; then
      echo ">> version.json: \$PARENT_VER"
    fi
  fi

  PKG_DUMP=\$(\$ADB \$ADB_FLAGS shell dumpsys package "\$pkg" 2>/dev/null | tr -d '\\r' || true)

  _df_perm_granted() {
    local perm="\$1"
    printf '%s\\n' "\$PKG_DUMP" | grep -E "\$perm" | grep -q 'granted=true'
  }

  echo ">> [SOP 5] 알람 권한 (실기기)"
  if _df_perm_granted 'android.permission.USE_EXACT_ALARM'; then
    echo "OK: USE_EXACT_ALARM — 허용됨"
  elif _df_perm_granted 'android.permission.SCHEDULE_EXACT_ALARM'; then
    echo "OK: SCHEDULE_EXACT_ALARM — 허용됨"
  else
    EXACT_STATE=\$(\$ADB \$ADB_FLAGS shell cmd alarm get-schedule-exact-alarm-permission-state "\$pkg" 2>/dev/null | tr -d '\\r' || true)
    if [ "\$EXACT_STATE" = "allowed" ]; then
      echo "OK: exact alarm — allowed (\$EXACT_STATE)"
    else
      echo "▌ WARN: exact alarm — \${EXACT_STATE:-unknown} · 설정 → 알람 및 리마인더"
    fi
  fi

  if _df_perm_granted 'android.permission.USE_FULL_SCREEN_INTENT'; then
    echo "OK: USE_FULL_SCREEN_INTENT — 허용됨"
  else
    FSI=\$(\$ADB \$ADB_FLAGS shell cmd notification get-FSI-state "\$pkg" 2>/dev/null | tr -d '\\r' || true)
    if [ "\$FSI" = "allowed" ] || [ "\$FSI" = "1" ]; then
      echo "OK: full-screen intent — allowed"
    else
      echo "▌ WARN: full-screen intent — \${FSI:-unknown} · 잠금 화면 알람에 필요"
    fi
  fi

  if _df_perm_granted 'android.permission.POST_NOTIFICATIONS'; then
    echo "OK: POST_NOTIFICATIONS — 허용됨"
  else
    echo "▌ WARN: POST_NOTIFICATIONS **미허용** — 알람이 안 울릴 수 있어요"
    echo "▌ 폰에서: 설정 → 앱 → RiseSync(또는 \$pkg) → **알림 허용**"
    echo "▌ 또는 앱 실행 → 「시작하기」→ 권한 설정에서 알림 허용"
    echo "▌ Delete Fix self-heal: 알림 설정 화면 열기 시도…"
    \$ADB \$ADB_FLAGS shell am start -a android.settings.APP_NOTIFICATION_SETTINGS \\
      --es android.provider.extra.APP_PACKAGE "\$pkg" \\
      --es app_package "\$pkg" \\
      --es android.provider.extra.CHANNEL_ID "\$pkg" 2>/dev/null || \\
    \$ADB \$ADB_FLAGS shell am start -a android.settings.APPLICATION_DETAILS_SETTINGS \\
      -d "package:\$pkg" 2>/dev/null || true
  fi

  echo ""
  echo ">> [SOP 5·Mac] 알람 단위 테스트 (47/47 통과 기준 — USB 설치 **후** Mac에서)"
  local tests=""
  for t in \\
    test/core/alarm_reliability_guards_test.dart \\
    test/core/chat_routing_test.dart \\
    test/services/alarm_scheduler_config_test.dart; do
    if [ -f "\$t" ]; then
      tests="\$tests \$t"
    fi
  done
  if [ -n "\$tests" ]; then
    echo "▌ cd \"\$PROJECT_ROOT\" && flutter test\$tests"
    echo "▌ 영역: alarm_reliability_guards · chat_routing · alarm_scheduler_config (+ 기존 sleep/onboarding)"
  else
    echo "▌ alarm 단위 테스트 파일 없음 — 생략"
  fi
  if [ -x "\$PROJECT_ROOT/../scripts/rebuild.sh" ]; then
    echo "▌ 재빌드: cd \"\$(dirname "\$PROJECT_ROOT")\" && ./scripts/rebuild.sh flutter-android"
  fi
  echo "▌ iOS 대비 Android TODO: EverydayAlarmReliabilityScenarios · CLVisit — TODO.md 참고"
}
_df_audit_alarm_reliability
'''.trim();
  }
}
