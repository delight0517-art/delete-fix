/// **Guaranteed** USB install via adb (uninstall + reinstall fallbacks).
///
/// Replaces flutter-install-first — `flutter install` often stalls or silently
/// skips when wireless scan errors appear in `flutter devices`.
abstract final class AndroidAdbForceInstall {
  AndroidAdbForceInstall._();

  static const String capability = 'android_adb_force_install';

  /// Primary `[SOP 4]` install path for device-install Terminal scripts.
  static String guaranteedInstallBlock() {
    return r'''
_df_adb_guaranteed_install() {
  if [ -z "${APK:-}" ] || [ ! -f "$APK" ]; then
    echo "FAIL: release APK not found for install"
    exit 1
  fi
  ADB="$(command -v adb || echo adb)"
  ADB_FLAGS=""
  if [ -n "${ADB_SERIAL:-}" ]; then
    ADB_FLAGS="-s $ADB_SERIAL"
  fi

  echo ">> [SOP 4] adb guaranteed install (replace · 무조건 설치)"
  echo "   APK: $APK"
  $ADB $ADB_FLAGS wait-for-device 2>/dev/null || true
  $ADB $ADB_FLAGS get-state 2>/dev/null | grep -q device || {
    echo "FAIL: adb device not ready — USB 디버깅·케이블 확인"
    exit 1
  }

  _df_try_install() {
    $ADB $ADB_FLAGS install -r -d "$APK"
    return $?
  }

  INSTALL_CODE=0
  _df_try_install || INSTALL_CODE=$?
  if [ "$INSTALL_CODE" -ne 0 ]; then
    echo "▌ Delete Fix self-heal: adb install exit $INSTALL_CODE — uninstall + reinstall"
    if [ -n "${PACKAGE_ID:-}" ]; then
      $ADB $ADB_FLAGS uninstall "$PACKAGE_ID" 2>/dev/null || true
    else
      APK_PKG=$($ADB $ADB_FLAGS shell pm list packages -f 2>/dev/null | head -1 || true)
      echo "   (PACKAGE_ID unset — uninstall skipped unless known)"
    fi
    _df_try_install || INSTALL_CODE=$?
  fi
  if [ "$INSTALL_CODE" -ne 0 ]; then
    echo "▌ Delete Fix self-heal: adb install retry with -t (testOnly)"
    $ADB $ADB_FLAGS install -r -d -t "$APK" || INSTALL_CODE=$?
  fi
  if [ "$INSTALL_CODE" -ne 0 ]; then
    echo "FAIL: adb guaranteed install exit $INSTALL_CODE"
    echo "HINT: adb devices · USB 디버깅 · 서명/other flavor APK 충돌 확인"
    exit 1
  fi
  echo "OK: adb guaranteed install succeeded"

  VERIFY_PKG="${PACKAGE_ID:-}"
  if [ -n "$VERIFY_PKG" ]; then
    echo ">> verify: dumpsys package $VERIFY_PKG"
    $ADB $ADB_FLAGS shell dumpsys package "$VERIFY_PKG" 2>/dev/null \
      | grep -E 'versionName=|versionCode=' | head -2 | tr -d '\r' | sed 's/^/   /' || true
    echo ">> launch $VERIFY_PKG"
    $ADB $ADB_FLAGS shell monkey -p "$VERIFY_PKG" \
      -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
  fi
}
_df_adb_guaranteed_install
'''.trim();
  }
}
