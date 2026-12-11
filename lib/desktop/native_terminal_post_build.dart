import 'ios_install_version_floor.dart';

/// Shell snippets appended after native `xcodebuild` in Mac Terminal scripts.
abstract final class NativeTerminalPostBuild {
  NativeTerminalPostBuild._();

  static String _q(String s) => "'${s.replaceAll("'", "'\\''")}'";

  /// Before `open` on Mac, refuse iOS `.app` bundles (Release-iphoneos /
  /// LSRequiresIPhoneOS) and optionally try devicectl install.
  static final String _shellRejectIosAppOnMacOpen =
      IosInstallVersionFloor.bashHelperBlock() + r'''
# === Delete Fix · iOS .app 을 Mac open 으로 열지 않음 ===
deletefix_app_is_ios_only() {
  [[ "$DF_APP" == *Release-iphoneos* ]] && return 0
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSRequiresIPhoneOS' "$DF_APP/Info.plist" 2>/dev/null || echo false)" == "true" ]] && return 0
  return 1
}
deletefix_try_install_ios_app_to_phone() {
  echo "▌ iOS 빌드 산출물: $DF_APP"
  echo "▌ Mac에서는 실행 불가 — USB iPhone 에 설치를 시도합니다."
  DF_BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DF_APP/Info.plist" 2>/dev/null || true)
  DF_DEV=""
  if command -v xcrun >/dev/null 2>&1; then
    DF_DEV=$(xcrun devicectl list devices 2>/dev/null | /usr/bin/awk '
      ($0 ~ /connected/ || $0 ~ /available \(paired/) && ($0 ~ /iPhone|iPad/) {
        if (match($0, /[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}/)) {
          print substr($0, RSTART, RLENGTH); exit
        }
      }
    ' | /usr/bin/tr -d '\r')
  fi
  if [[ -z "$DF_DEV" ]]; then
    echo "▌ USB iPhone 이 없어요 — Delete Fix → **iPhone 탭 → 재설치**."
    echo "▌ 산출물 경로: $DF_APP"
    return 1
  fi
  _df_ios_install_version_floor "$DF_APP" "$DF_DEV" "$DF_BUNDLE" || return 1
  echo "▌ 연결 기기 UUID: $DF_DEV — devicectl 설치 시도…"
  set +e
  xcrun devicectl device install app --device "$DF_DEV" "$DF_APP" 2>&1
  DF_INSTALL_RC=$?
  set -e
  if [[ $DF_INSTALL_RC -eq 0 ]]; then
    echo "▌ ✓ 폰에 설치됨"
    if [[ -n "$DF_BUNDLE" ]]; then
      xcrun devicectl device process launch --device "$DF_DEV" "$DF_BUNDLE" 2>&1 || true
    fi
    return 0
  fi
  echo "▌ 설치 실패 (exit $DF_INSTALL_RC) — Signing·Team 확인 후 iPhone 탭 재설치."
  return 1
}
''';

  static String _shellOpenMacAppOrFail() {
    return '''
$_shellRejectIosAppOnMacOpen
if deletefix_app_is_ios_only; then
  deletefix_try_install_ios_app_to_phone || exit 1
else
  # === Delete Fix · 새 빌드를 /Applications/ 에 덮어쓰고 실행 ===
  deletefix_plist_read() {
    /usr/libexec/PlistBuddy -c "Print :\$2" "\$1/Contents/Info.plist" 2>/dev/null || true
  }
  DF_APP_BASENAME=\$(/usr/bin/basename "\$DF_APP")
  DF_APP_NAME="\${DF_APP_BASENAME%.app}"
  DF_DEST_APP="/Applications/\${DF_APP_BASENAME}"
  DF_NEW_BUNDLE=\$(deletefix_plist_read "\$DF_APP" CFBundleIdentifier)
  DF_NEW_VER=\$(deletefix_plist_read "\$DF_APP" CFBundleShortVersionString)
  DF_NEW_BUILD=\$(deletefix_plist_read "\$DF_APP" CFBundleVersion)
  echo "▌ ─── Delete Fix · Mac 자동 배포 (최신 빌드 → /Applications/) ───"
  echo "▌ 새 빌드: \${DF_NEW_VER:-?}+\${DF_NEW_BUILD:-?} · bundle=\${DF_NEW_BUNDLE:-?}"
  echo "▌ 사용자 데이터는 ~/Library/ 에 있어 .app 교체로 지워지지 않습니다."
  if [[ -n "\$DF_NEW_BUNDLE" ]]; then
    echo "▌   · Application Support: \$HOME/Library/Application Support/\${DF_APP_NAME}"
    echo "▌   · Preferences: \$HOME/Library/Preferences/\${DF_NEW_BUNDLE}.plist"
  fi
  echo "▌ 1/5 실행 중인 \${DF_APP_NAME} 종료…"
  /usr/bin/osascript -e "tell application \\"\${DF_APP_NAME}\\" to quit" 2>/dev/null || true
  /bin/sleep 1
  /usr/bin/killall "\${DF_APP_NAME}" 2>/dev/null || true
  /bin/sleep 1
  if [[ -d "\$DF_DEST_APP" ]]; then
    DF_OLD_VER=\$(deletefix_plist_read "\$DF_DEST_APP" CFBundleShortVersionString)
    DF_OLD_BUILD=\$(deletefix_plist_read "\$DF_DEST_APP" CFBundleVersion)
    echo "▌   이전 설치: \${DF_OLD_VER:-?}+\${DF_OLD_BUILD:-?} (\$DF_DEST_APP)"
  fi
  echo "▌ 2/5 /Applications/ 의 이전 .app 삭제 (Library 데이터는 유지)…"
  if [[ -d "\$DF_DEST_APP" ]]; then
    /bin/rm -rf "\$DF_DEST_APP" 2>/dev/null || {
      echo "▌   권한 부족 — sudo 로 재시도 (암호 입력 필요)"
      /usr/bin/sudo /bin/rm -rf "\$DF_DEST_APP"
    }
  fi
  echo "▌ 3/5 새 빌드 → /Applications/ 복사…"
  if ! /bin/cp -R "\$DF_APP" "/Applications/" 2>/dev/null; then
    echo "▌   권한 부족 — sudo 로 재시도"
    /usr/bin/sudo /bin/cp -R "\$DF_APP" "/Applications/"
  fi
  if [[ -d "\$DF_DEST_APP" ]]; then
    /System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister -f -R -trusted "\$DF_DEST_APP" 2>/dev/null || true
    DF_INST_VER=\$(deletefix_plist_read "\$DF_DEST_APP" CFBundleShortVersionString)
    DF_INST_BUILD=\$(deletefix_plist_read "\$DF_DEST_APP" CFBundleVersion)
    echo "▌ 4/5 설치 확인: \${DF_INST_VER:-?}+\${DF_INST_BUILD:-?} @ \$DF_DEST_APP"
    if [[ -n "\$DF_NEW_BUILD" && "\$DF_INST_BUILD" != "\$DF_NEW_BUILD" ]]; then
      echo "▌ ⚠ 설치된 빌드 번호가 새 산출물과 다릅니다 — 복사·권한을 확인하세요."
    fi
    echo "▌ 5/5 새 버전만 실행 (이전 프로세스는 종료됨): \$DF_DEST_APP"
    /usr/bin/open "\$DF_DEST_APP"
  else
    echo "▌ ⚠ /Applications/ 복사 실패 — 빌드 폴더에서 직접 실행"
    /usr/bin/open -W "\$DF_APP"
  fi
fi
''';
  }

  /// After `flutter build macos` + `xcodebuild -derivedDataPath build/macos`.
  /// Does not assume `.app` name matches `pubspec.yaml` `name:`.
  static String shellAfterFlutterMacBuild({
    required String projectRoot,
    String? preferredAppBaseName,
  }) {
    final String qDd = _q('$projectRoot/build/macos');
    final String? base = preferredAppBaseName?.trim();
    final bool hasPrefer = base != null && base.isNotEmpty;
    final String preferFind = hasPrefer
        ? '''
DF_APP=\$(/usr/bin/find "\$DF_DD/Build/Products" -maxdepth 5 -name '${base}.app' -type d 2>/dev/null | /usr/bin/head -1)'''
        : '';
    return '''
# === Delete Fix · Flutter Mac 빌드 후 실행 ===
DF_DD=$qDd
DF_APP=""
$preferFind
if [[ -z "\$DF_APP" ]]; then
  DF_APP=\$(/usr/bin/find "\$DF_DD/Build/Products/Release" -maxdepth 1 -name '*.app' -type d 2>/dev/null | /usr/bin/head -1)
fi
if [[ -z "\$DF_APP" ]]; then
  DF_APP=\$(/usr/bin/find "\$DF_DD/Build/Products" -maxdepth 5 -name '*.app' -type d 2>/dev/null | /usr/bin/grep -v '/PlugIns/' | /usr/bin/head -1)
fi
if [[ -n "\$DF_APP" && -d "\$DF_APP" ]]; then
${_shellOpenMacAppOrFail()}
else
  echo "▌ .app 을 찾지 못했습니다 (pubspec 이름 ≠ Xcode PRODUCT_NAME 일 수 있음)."
  echo "▌ Finder에서 확인: \$DF_DD/Build/Products"
  /usr/bin/open "\$DF_DD/Build/Products" 2>/dev/null || true
fi
''';
  }

  /// [derivedDataPath] = `build/DeleteFixNativeDerivedData`
  /// [preferredAppBaseName] e.g. `Veli` (without `.app`)
  static String shellAfterBuild({
    required String derivedDataPath,
    required bool iosDestination,
    String? preferredAppBaseName,
  }) {
    final String qDd = _q(derivedDataPath);
    final String? base = preferredAppBaseName?.trim();
    final bool hasPrefer = base != null && base.isNotEmpty;

    if (!iosDestination) {
      final String preferFind = hasPrefer
          ? '''
DF_APP=\$(/usr/bin/find "\$DF_DD/Build/Products" -maxdepth 5 -name '${base}.app' -type d 2>/dev/null | /usr/bin/head -1)'''
          : '';
      return '''
# === Delete Fix · 빌드 후 Mac 실행 ===
DF_DD=$qDd
DF_APP=""
$preferFind
if [[ -z "\$DF_APP" ]]; then
  DF_APP=\$(/usr/bin/find "\$DF_DD/Build/Products" -maxdepth 5 -name '*.app' -type d 2>/dev/null | /usr/bin/grep -v '/PlugIns/' | /usr/bin/grep -v 'iphoneos' | /usr/bin/grep -v '\.appex' | /usr/bin/head -1)
fi
if [[ -n "\$DF_APP" && -d "\$DF_APP" ]]; then
${_shellOpenMacAppOrFail()}
else
  echo "▌ .app 을 찾지 못했습니다 (Release-iphoneos 는 Mac 실행 불가)."
  echo "▌ Mac 전용 타깃(예: VeliMac.xcodeproj)이 있으면 Delete Fix Mac 탭에서 다시 빌드하세요."
  echo "▌ Finder에서 확인: \$DF_DD"
  /usr/bin/open "\$DF_DD" 2>/dev/null || true
fi
''';
    }

    final String preferIos = hasPrefer
        ? '''
if [[ -n "\$DF_PRODUCTS" && -d "\$DF_PRODUCTS/${base}.app" ]]; then
  DF_APP="\$DF_PRODUCTS/${base}.app"
fi'''
        : '';

    return '''
# === Delete Fix · 빌드 후 iPhone 설치·실행 (Mac open 불가) ===
DF_DD=$qDd
DF_PRODUCTS="\$(/usr/bin/find "\$DF_DD/Build/Products" -maxdepth 1 -type d -name 'Release-iphoneos' 2>/dev/null | /usr/bin/head -1)"
DF_APP=""
$preferIos
if [[ -z "\$DF_APP" && -n "\$DF_PRODUCTS" ]]; then
  for _df_cand in "\$DF_PRODUCTS"/*.app; do
    [[ -d "\$_df_cand" ]] || continue
    DF_APP="\$_df_cand"
    break
  done
fi
if [[ -z "\$DF_APP" || ! -d "\$DF_APP" ]]; then
  echo "▌ iOS .app 을 찾지 못했어요 — Delete Fix iPhone 탭에서 재설치하세요."
  echo "▌ 경로: \$DF_DD"
  exit 0
fi
echo "▌ iOS 빌드 산출물: \$DF_APP"
echo "▌ (Mac에서는 더블클릭 실행 불가 — iPhone에 설치해야 합니다.)"
DF_BUNDLE=\$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "\$DF_APP/Info.plist" 2>/dev/null || true)
DF_DEV=""
if command -v xcrun >/dev/null 2>&1; then
  # CoreDevice UUID (3rd column) — NOT model suffix like (iPhone15,2).
  DF_DEV=\$(xcrun devicectl list devices 2>/dev/null | /usr/bin/awk '
    (\$0 ~ /connected/ || \$0 ~ /available \\(paired/) && (\$0 ~ /iPhone|iPad/) {
      if (match(\$0, /[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}/)) {
        print substr(\$0, RSTART, RLENGTH); exit
      }
    }
  ' | /usr/bin/tr -d '\\r')
fi
if [[ -z "\$DF_DEV" ]]; then
  echo "▌ USB iPhone 이 보이지 않아 자동 설치를 건너뜁니다."
  echo "▌ 케이블·신뢰·개발자 모드 확인 후 Delete Fix → iPhone 탭 → 재설치."
  exit 0
fi
${IosInstallVersionFloor.bashHelperBlock()}
_df_ios_install_version_floor "\$DF_APP" "\$DF_DEV" "\$DF_BUNDLE" || exit 1
echo "▌ 연결 기기 UUID: \$DF_DEV — devicectl 설치 시도…"
set +e
xcrun devicectl device install app --device "\$DF_DEV" "\$DF_APP" 2>&1
DF_INSTALL_RC=\$?
set -e
if [[ \$DF_INSTALL_RC -eq 0 ]]; then
  echo "▌ ✓ 폰에 설치됨"
  if [[ -n "\$DF_BUNDLE" ]]; then
    echo "▌ 앱 실행 시도…"
    xcrun devicectl device process launch --device "\$DF_DEV" "\$DF_BUNDLE" 2>&1 || true
  fi
else
  echo "▌ 설치 실패 (exit \$DF_INSTALL_RC) — Signing·Team·Developer Program 확인 후"
  echo "▌ Xcode에서 메인 앱·확장 타깃 서명을 맞추고 ▶ Run 을 권장합니다."
fi
''';
  }
}
