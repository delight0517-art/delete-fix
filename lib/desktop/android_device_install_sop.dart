import 'dart:io';

import 'android_adb_force_install.dart';
import 'android_alarm_reliability_probe.dart';
import 'android_build_busy_guard.dart';

/// Proven **Android USB device install** SOP encoded for generated Terminal scripts.
///
/// Order (single path — do not run iOS Delete Fix Terminal concurrently):
/// 0. `flutter devices` — android-arm64 present
/// 1. Wait until `is-build-busy.sh` reports idle (or generic busy probe)
/// 2. Parent `sync-version.sh` when present
/// 3. `flutter build apk --release` (handled by compileSdk guard block)
/// 4. **adb guaranteed install** (uninstall + reinstall fallbacks)
abstract final class AndroidDeviceInstallSop {
  AndroidDeviceInstallSop._();

  static const String capability = 'android_device_install_sop';

  /// Parent repo scripts relative to a Flutter project root.
  static Future<AndroidParentScripts> discoverScripts(String projectRoot) async {
    final String root = projectRoot.trim();
    final List<String> roots = <String>[
      root,
      Directory(root).parent.path,
    ];
    String? busy;
    String? syncVersion;
    for (final String base in roots) {
      final File busyScript = File('$base/scripts/is-build-busy.sh');
      if (busy == null && await busyScript.exists()) {
        busy = busyScript.path;
      }
      final File syncScript = File('$base/scripts/sync-version.sh');
      if (syncVersion == null && await syncScript.exists()) {
        syncVersion = syncScript.path;
      }
    }
    return AndroidParentScripts(
      isBuildBusyScript: busy,
      syncVersionScript: syncVersion,
    );
  }

  /// Steps 0–2 + pub get before Gradle (device-install Terminal scripts only).
  static String terminalPreambleBlock({
    String flutterInvoke = 'flutter',
    String adbSerialShellVar = r'${ADB_SERIAL:-}',
    String? deviceNameHint,
    required String projectSlug,
  }) {
    final String hintPy = deviceNameHint == null || deviceNameHint.isEmpty
        ? 'None'
        : deviceNameHint.replaceAll("'", "\\'");
    return '''
echo "━━━ Delete Fix · Android 실기기 설치 SOP ━━━"
echo "▌ 한 번에 **Android 경로만** — iOS Delete Fix Terminal과 **동시 실행 금지**"
echo ">> [SOP 0] flutter devices (android-arm64 · USB 디버깅)"
$flutterInvoke devices
FLUTTER_DEVICE_ID=""
if command -v python3 >/dev/null 2>&1; then
  FLUTTER_MACHINE=\$($flutterInvoke devices --machine 2>/dev/null || true)
  FLUTTER_DEVICE_ID=\$(printf '%s' "\$FLUTTER_MACHINE" | ADB_SERIAL="$adbSerialShellVar" DEVICE_HINT='$hintPy' python3 - <<'DF_PICK_ANDROID_PY'
import json, os, sys
serial = (os.environ.get("ADB_SERIAL") or "").strip()
hint = (os.environ.get("DEVICE_HINT") or "").strip().lower()
raw = sys.stdin.read() or "[]"
try:
    devices = json.loads(raw)
except json.JSONDecodeError:
    devices = []
physical = [
    d for d in devices
    if isinstance(d, dict)
    and "android" in (d.get("targetPlatform") or "").lower()
    and not d.get("emulator")
]
if not physical:
    sys.exit(0)
for d in physical:
    if (d.get("id") or "") == serial:
        print(serial)
        sys.exit(0)
if hint:
    named = [d for d in physical if hint in (d.get("name") or "").lower()]
    if len(named) == 1:
        print(named[0].get("id") or "")
        sys.exit(0)
if len(physical) == 1:
    print(physical[0].get("id") or "")
DF_PICK_ANDROID_PY
)
fi
if [ -z "\$FLUTTER_DEVICE_ID" ] && [ -n "$adbSerialShellVar" ]; then
  FLUTTER_DEVICE_ID="$adbSerialShellVar"
  echo "▌ Flutter device id = adb serial (\$FLUTTER_DEVICE_ID)"
fi
if [ -z "\$FLUTTER_DEVICE_ID" ]; then
  echo "WARN: android-arm64 기기를 flutter devices 에서 찾지 못했어요 — USB·개발자 옵션 확인"
fi

${AndroidBuildBusyGuard.embedBlock(projectSlug: projectSlug)}

_df_run_sync_version_if_present() {
  local sync=""
  for s in "\$PROJECT_ROOT/../scripts/sync-version.sh" "\$PROJECT_ROOT/scripts/sync-version.sh"; do
    if [ -x "\$s" ]; then sync="\$s"; break; fi
  done
  if [ -z "\$sync" ]; then
    echo "▌ [SOP 2] sync-version.sh 없음 — 생략"
    return 0
  fi
  echo ">> [SOP 2] sync-version (\$sync)"
  bash "\$sync"
}
_df_run_sync_version_if_present

echo ">> [SOP 3 prep] flutter pub get"
$flutterInvoke pub get
'''.trim();
  }

  /// Step 4 — **adb guaranteed install** (replace flutter-install-first).
  static String installBlock() {
    return '''
${AndroidAdbForceInstall.guaranteedInstallBlock()}
${AndroidAlarmReliabilityProbe.postInstallAuditBlock()}
'''.trim();
  }
}

class AndroidParentScripts {
  const AndroidParentScripts({
    this.isBuildBusyScript,
    this.syncVersionScript,
  });

  final String? isBuildBusyScript;
  final String? syncVersionScript;

  bool get hasParentWorkflow =>
      isBuildBusyScript != null || syncVersionScript != null;
}
