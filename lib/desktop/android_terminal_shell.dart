import 'dart:io';

import 'android_compile_sdk_bash_guard.dart';

/// Safe zsh/bash quoting for Android APK Terminal scripts and copy-paste blocks.
abstract final class AndroidTerminalShell {
  AndroidTerminalShell._();

  static String singleQuoted(String s) => "'${s.replaceAll("'", "'\\''")}'";

  /// Assigns [exportApkPath] and [projectRoot] — always use `"$VAR"` in scripts.
  static String exportPathVars({
    required String projectRoot,
    required String exportApkPath,
    String? adbSerial,
    String? applicationId,
  }) {
    final StringBuffer b = StringBuffer()
      ..writeln('PROJECT_ROOT=${singleQuoted(projectRoot)}')
      ..writeln('EXPORT_APK=${singleQuoted(exportApkPath)}');
    if (adbSerial != null && adbSerial.trim().isNotEmpty) {
      b.writeln('ADB_SERIAL=${singleQuoted(adbSerial.trim())}');
    }
    if (applicationId != null && applicationId.trim().isNotEmpty) {
      b.writeln('PACKAGE_ID=${singleQuoted(applicationId.trim())}');
    }
    return b.toString().trim();
  }

  static String exportAabPathVars({
    required String projectRoot,
    required String exportAabPath,
  }) {
    return '''
PROJECT_ROOT=${singleQuoted(projectRoot)}
EXPORT_AAB=${singleQuoted(exportAabPath)}
'''
        .trim();
  }

  /// `adb -s SERIAL install -r` after APK path is in [apkShellVar].
  ///
  /// Prints pre-install proof (APK size/mtime/sha + package/versionName/versionCode
  /// when `aapt` is reachable) and post-install proof (`dumpsys package` on the
  /// device) so the user can confirm the freshly built APK is what actually
  /// landed on the phone — instead of suspecting a stale or wrong-platform build.
  static const String adbInstallToDeviceBlock = r'''
ADB="$(command -v adb || echo adb)"
ADB_FLAGS=""
if [ -n "${ADB_SERIAL:-}" ]; then
  ADB_FLAGS="-s $ADB_SERIAL"
fi

echo ">> APK to install:"
echo "   path : $APK"
APK_SIZE=$(stat -f%z "$APK" 2>/dev/null || stat -c%s "$APK" 2>/dev/null || echo "?")
APK_MTIME=$(stat -f%Sm -t '%Y-%m-%d %H:%M:%S' "$APK" 2>/dev/null || stat -c%y "$APK" 2>/dev/null || echo "?")
APK_SHA=$( { shasum -a 256 "$APK" 2>/dev/null || true; } | awk '{print substr($1,1,12)}')
echo "   size : $APK_SIZE bytes"
echo "   mtime: $APK_MTIME"
echo "   sha  : ${APK_SHA:-?} (sha256, first 12)"

AAPT=""
_df_try_aapt() {
  if [ -z "$AAPT" ] && [ -n "${1:-}" ] && [ -x "$1" ]; then AAPT="$1"; fi
  return 0
}
_df_try_aapt "$(command -v aapt 2>/dev/null)"
_df_try_aapt "$(command -v aapt2 2>/dev/null)"
for _d in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$HOME/Library/Android/sdk"; do
  [ -n "$_d" ] || continue
  for _c in "$_d"/build-tools/*/aapt "$_d"/build-tools/*/aapt2; do
    _df_try_aapt "$_c"
  done
done

APK_PKG=""
APK_VCODE=""
APK_VNAME=""
if [ -n "$AAPT" ]; then
  BADGING=$("$AAPT" dump badging "$APK" 2>/dev/null || true)
  APK_PKG=$(printf '%s\n' "$BADGING" | sed -n "s/.*package: name='\([^']*\)'.*/\1/p" | head -1)
  APK_VCODE=$(printf '%s\n' "$BADGING" | sed -n "s/.*versionCode='\([^']*\)'.*/\1/p" | head -1)
  APK_VNAME=$(printf '%s\n' "$BADGING" | sed -n "s/.*versionName='\([^']*\)'.*/\1/p" | head -1)
  echo "   pkg  : ${APK_PKG:-?}"
  echo "   ver  : ${APK_VNAME:-?} (${APK_VCODE:-?})"
  if [ -n "$APK_PKG" ] && [ -n "${PACKAGE_ID:-}" ] && [ "$APK_PKG" != "$PACKAGE_ID" ]; then
    echo "WARN: APK package ($APK_PKG) != expected ($PACKAGE_ID)"
  fi
else
  echo "   (aapt not on PATH or in \$ANDROID_HOME/build-tools — skipping APK metadata read)"
fi

echo ">> adb devices"
$ADB devices
echo ">> adb install -r (connected phone)"
$ADB $ADB_FLAGS install -r "$APK"
INSTALL_CODE=$?
if [ "$INSTALL_CODE" -ne 0 ]; then
  echo "FAIL: adb install exit $INSTALL_CODE"
  exit 1
fi
echo "OK: installed on device"

VERIFY_PKG="${APK_PKG:-${PACKAGE_ID:-}}"
if [ -n "$VERIFY_PKG" ]; then
  echo ">> verify on device: dumpsys package $VERIFY_PKG"
  DEVICE_INFO=$($ADB $ADB_FLAGS shell "dumpsys package $VERIFY_PKG 2>/dev/null | grep -E 'versionName=|versionCode=|lastUpdateTime=' | head -5" 2>/dev/null | tr -d '\r' || true)
  if [ -z "$DEVICE_INFO" ]; then
    echo "WARN: device returned no package info for $VERIFY_PKG (앱이 깔리지 않았거나 패키지명이 다를 수 있어요)"
  else
    printf '%s\n' "$DEVICE_INFO" | sed 's/^/   /'
    if [ -n "$APK_VNAME" ]; then
      if printf '%s\n' "$DEVICE_INFO" | grep -q "versionName=$APK_VNAME"; then
        echo "OK: 폰의 versionName이 방금 빌드한 APK와 일치 ($APK_VNAME)"
      else
        echo "WARN: 폰의 versionName이 APK($APK_VNAME)와 달라요 — 다른 빌드가 깔린 상태일 수 있어요"
      fi
    fi
  fi
fi

if [ -n "${PACKAGE_ID:-}" ]; then
  echo ">> launch $PACKAGE_ID"
  $ADB $ADB_FLAGS shell monkey -p "$PACKAGE_ID" \
    -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
fi
''';

  /// `mkdir` + `cp` after [apkShellVar] holds the built APK path.
  static String copyApkToExportBlock({String apkShellVar = r'$APK'}) {
    return '''
mkdir -p "\$(dirname "\$EXPORT_APK")"
cp "$apkShellVar" "\$EXPORT_APK"
echo "OK: $apkShellVar -> \$EXPORT_APK"
'''
        .trim();
  }

  /// Captures `flutter build apk` exit code; never install when build failed.
  static String flutterBuildApkGuardBlock({
    String flutterQuoted = 'flutter',
    String extraFlutterArgs = '',
  }) {
    return AndroidCompileSdkBashGuard.preFlutterBuildAndRetryBlock(
      flutterInvoke: flutterQuoted,
      extraFlutterArgs: extraFlutterArgs,
    );
  }

  /// Reject APK artifacts produced before this script's build started.
  static const String rejectStaleApkAfterFailedBuildBlock = r'''
if [ -n "${APK:-}" ] && [ -f "$APK" ]; then
  APK_MTIME_SEC=$(stat -f %m "$APK" 2>/dev/null || stat -c %Y "$APK" 2>/dev/null || echo 0)
  if [ "$APK_MTIME_SEC" -lt "$DF_BUILD_STARTED" ]; then
    echo "FAIL: APK is older than this build run — stale file: $APK"
    echo "HINT: flutter build 가 실패했거나 오래된 산출물입니다. Delete Fix에서 다시 빌드하세요."
    exit 1
  fi
fi
''';

  /// After `flutter build apk` — explains false "Gradle failed to produce apk".
  static const String flutterApkBuildOutcomeBlock = r'''
if [ "$FLUTTER_CODE" -ne 0 ]; then
  echo "▌ Flutter 종료 코드: $FLUTTER_CODE"
  echo "▌ productFlavors 가 있으면 APK 이름이 app-release.apk 가 아니라"
  echo "▌   app-<flavor>-release.apk (예: app-editor-release.apk) 일 수 있어요."
  echo "▌ Delete Fix 가 아래에서 실제 APK 를 찾아 설치·복사를 계속합니다."
fi
''';

  /// Newest `*release*.apk` under `build/app/outputs` (flavor-aware).
  ///
  /// Avoids `case … continue ;;` inside a pipeline — macOS bash 3.2 rejects it.
  static const String findReleaseApkBlock = r'''
APK=""
if [ -d build/app/outputs ]; then
  APK=$(find build/app/outputs -type f -name '*.apk' 2>/dev/null \
    | grep -vi debug \
    | grep -i release \
    | while read -r f; do
        stat -f "%m %N" "$f" 2>/dev/null || stat -c "%Y %n" "$f" 2>/dev/null
      done \
    | sort -rn \
    | head -1 \
    | cut -d' ' -f2-)
fi
if [ -z "$APK" ] || [ ! -f "$APK" ]; then
  APK=$(find build -name 'app-*-release.apk' 2>/dev/null | head -1 || true)
fi
if [ -z "$APK" ] || [ ! -f "$APK" ]; then
  APK=$(find build -name 'app-release.apk' 2>/dev/null | head -1 || true)
fi
''';

  /// Newest `*release*.aab` under `build/app/outputs/bundle`.
  static const String findReleaseAabBlock = r'''
AAB=""
if [ -d build/app/outputs/bundle ]; then
  AAB=$(find build/app/outputs/bundle -type f -name '*.aab' 2>/dev/null \
    | grep -vi debug \
    | grep -i release \
    | while read -r f; do
        stat -f "%m %N" "$f" 2>/dev/null || stat -c "%Y %n" "$f" 2>/dev/null
      done \
    | sort -rn \
    | head -1 \
    | cut -d' ' -f2-)
fi
if [ -z "$AAB" ] || [ ! -f "$AAB" ]; then
  AAB=$(find build -name 'app-*-release.aab' 2>/dev/null | head -1 || true)
fi
if [ -z "$AAB" ] || [ ! -f "$AAB" ]; then
  AAB=$(find build -name 'app-release.aab' 2>/dev/null | head -1 || true)
fi
''';

  static const String rejectStaleAabAfterFailedBuildBlock = r'''
if [ -n "${AAB:-}" ] && [ -f "$AAB" ]; then
  AAB_MTIME_SEC=$(stat -f %m "$AAB" 2>/dev/null || stat -c %Y "$AAB" 2>/dev/null || echo 0)
  if [ "$AAB_MTIME_SEC" -lt "$DF_BUILD_STARTED" ]; then
    echo "FAIL: AAB is older than this build run — stale file: $AAB"
    echo "HINT: flutter build 가 실패했거나 오래된 산출물입니다. Delete Fix에서 다시 빌드하세요."
    exit 1
  fi
fi
''';

  static const String flutterAppbundleBuildOutcomeBlock = r'''
if [ "$FLUTTER_CODE" -ne 0 ]; then
  echo "▌ Flutter 종료 코드: $FLUTTER_CODE"
  echo "▌ productFlavors 가 있으면 AAB 이름이 app-release.aab 가 아니라"
  echo "▌   app-<flavor>-release.aab 일 수 있어요."
  echo "▌ Delete Fix 가 아래에서 실제 AAB 를 찾아 복사를 계속합니다."
fi
''';

  static String copyAabToExportBlock({String aabShellVar = r'$AAB'}) {
    return '''
case "$aabShellVar" in
  *.aab) ;;
  *) echo "FAIL: AAB build expected .aab, got: $aabShellVar"; exit 1 ;;
esac
case "\$EXPORT_AAB" in
  *.aab) ;;
  *) echo "FAIL: EXPORT_AAB must end with .aab, got: \$EXPORT_AAB"; exit 1 ;;
esac
mkdir -p "\$(dirname "\$EXPORT_AAB")"
cp "$aabShellVar" "\$EXPORT_AAB"
echo "OK: $aabShellVar -> \$EXPORT_AAB"
'''
        .trim();
  }

  static Future<String> resolveFlutterBin() async {
    final ProcessResult w = await Process.run('which', <String>[
      'flutter',
    ], runInShell: false);
    if (w.exitCode == 0) {
      final String p = w.stdout.toString().trim();
      if (p.isNotEmpty) return p;
    }
    const List<String> candidates = <String>[
      '/opt/homebrew/bin/flutter',
      '/usr/local/bin/flutter',
    ];
    for (final String p in candidates) {
      if (await File(p).exists()) return p;
    }
    return 'flutter';
  }
}
