#!/usr/bin/env bash
# Build and install Delete Fix on this Mac.
#
# • Icons are generated into AppIcon.appiconset before compile (fixes blank Dock icon).
# • The app is always installed to a fixed path: /Applications/Delete Fix.app
#   Every rebuild replaces that bundle — any Finder alias or symlink that points
#   there always opens the newest build (no "version 2 vs version 3" drift).
# Existing user-created Desktop aliases are left untouched.
#
# Daily use: open from Applications or the Desktop alias — do NOT use
# `flutter run -d macos` for everyday launching (closing the Terminal can quit
# the debug session). Use: open -a "/Applications/Delete Fix.app"
#
# Optional flags:
#   --fast        default — skip `flutter clean`, keep macOS build cache (minutes faster)
#   --full-clean  cold build — `flutter clean` then release (use when compile cache is wrong)
#   --sign "Developer ID Application: Your Name (TEAMID)"
#   --notarize  submit for notarization; uses NOTARYTOOL_PROFILE or Apple env vars
#   --no-notarize  local build/install without a notarization submission
#   --zip       (also produce build/Delete-Fix.zip for distribution)
#   --no-install (build only; do not replace the installed app)
#   --no-open   install the verified bundle but defer launch until a separate check
#
# Env: DELETE_FIX_BUILD_FULL_CLEAN=1  same as --full-clean
#
# Usage:
#   ./scripts/build_release.sh
#   ./scripts/build_release.sh --full-clean
#   ./scripts/build_release.sh --sign "Developer ID Application: Name (TEAMID)" --notarize --zip

set -euo pipefail

# Keep every self-build inside StorageGuard's reserved capacity budget. The
# guard is also the outer boundary for a full-clean retry; if it cannot reserve
# the requested peak while preserving 20 GiB, stop before touching build output.
if [[ "${DELETE_FIX_STORAGE_GUARD_ACTIVE:-0}" != "1" ]]; then
  STORAGE_GUARD="/Users/rogan/bin/storage-guard"
  if [[ ! -x "$STORAGE_GUARD" ]]; then
    echo "error: StorageGuard is unavailable; refusing an unguarded Delete Fix build." >&2
    exit 127
  fi
  PEAK_GIB=2
  for ARG in "$@"; do
    case "$ARG" in
      --full-clean|--zip|--notarize) PEAK_GIB=4 ;;
    esac
  done
  exec /usr/bin/env DELETE_FIX_STORAGE_GUARD_ACTIVE=1 "$STORAGE_GUARD" run \
    --task deletefix-self-build --peak-gib "$PEAK_GIB" \
    --target /System/Volumes/Data -- "$0" "$@"
fi

# Delete Fix.app (and other GUI launchers) often pass PATH without /usr/bin — then
# `dirname`, `git`, and CocoaPods break before this script can self-heal.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:${PATH:-}"
export LANG="${LANG:-en_US.UTF-8}"
export LC_ALL="${LC_ALL:-en_US.UTF-8}"

_SCRIPT_SRC="${BASH_SOURCE[0]:-$0}"
if command -v dirname >/dev/null 2>&1; then
  _SCRIPT_DIR="$(cd "$(dirname "$_SCRIPT_SRC")" && pwd)"
else
  _SCRIPT_DIR="$(cd "$(/usr/bin/dirname "$_SCRIPT_SRC")" && pwd)"
fi
ROOT_DIR="$(cd "$_SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"
SIGNING_ENV="${APPLE_SIGNING_ENV:-$HOME/appDev/tools/apple-signing.env}"
if [[ -r "$SIGNING_ENV" ]]; then
  source "$SIGNING_ENV"
fi

# Finder / GUI / minimal environments often launch this script without Flutter
# on PATH. Try common install locations before failing with "command not found".
ensure_flutter_on_path() {
  if command -v flutter >/dev/null 2>&1; then
    return 0
  fi
  if [[ -n "${FLUTTER_ROOT:-}" && -x "${FLUTTER_ROOT}/bin/flutter" ]]; then
    export PATH="${FLUTTER_ROOT}/bin:$PATH"
    command -v flutter >/dev/null 2>&1 && return 0
  fi
  local H="${HOME:-}"
  local d
  for d in \
    "$H/flutter/bin" \
    "$H/development/flutter/bin" \
    "$H/fvm/default/bin" \
    "/opt/homebrew/bin" \
    "/usr/local/bin"
  do
    if [[ -n "$d" && -x "$d/flutter" ]]; then
      export PATH="$d:$PATH"
      if command -v flutter >/dev/null 2>&1; then
        echo "▶︎ Flutter PATH: $d" >&2
        return 0
      fi
    fi
  done
  # Homebrew Cask: /opt/homebrew/Caskroom/flutter/<ver>/flutter/bin/flutter
  local g
  shopt -s nullglob
  for g in /opt/homebrew/Caskroom/flutter/*/flutter/bin \
           /usr/local/Caskroom/flutter/*/flutter/bin
  do
    if [[ -x "$g/flutter" ]]; then
      export PATH="$g:$PATH"
      echo "▶︎ Flutter PATH (Homebrew Cask): $g" >&2
      shopt -u nullglob
      command -v flutter >/dev/null 2>&1 && return 0
    fi
  done
  shopt -u nullglob
  # Last resort: login shell (picks up ~/.zprofile etc.)
  local SH="${SHELL:-/bin/zsh}"
  if [[ -x "$SH" ]]; then
    local fp
    fp="$("$SH" -l -c 'command -v flutter' 2>/dev/null || true)"
    if [[ -n "$fp" && -x "$fp" ]]; then
      export PATH="$(dirname "$fp"):$PATH"
      echo "▶︎ Flutter PATH (from $SH -l): $fp" >&2
      command -v flutter >/dev/null 2>&1 && return 0
    fi
  fi
  echo "error: flutter not found. Install Flutter or add it to PATH, or set FLUTTER_ROOT." >&2
  return 127
}

ensure_flutter_on_path || exit 127
FLUTTER_BUILD_DIR_CONFIG="$(flutter config --list 2>/dev/null | sed -n 's/^[[:space:]]*build-dir: //p' | head -1)"
FLUTTER_BUILD_DIR_CONFIG="${FLUTTER_BUILD_DIR_CONFIG:-build}"

# Flutter macOS builds still run the macOS Podfile when plugins are present.
# GUI / non-interactive shells often omit gem/rbenv shims from PATH.
ensure_cocoapods_on_path() {
  export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:${PATH:-}"
  if command -v pod >/dev/null 2>&1 && pod --version >/dev/null 2>&1; then
    echo "▶︎ CocoaPods: $(command -v pod)" >&2
    return 0
  fi
  local H="${HOME:-}"
  export PATH="/opt/homebrew/bin:/usr/local/bin:${H}/bin:${PATH:-}"
  local d
  shopt -s nullglob
  for d in "$H"/.gem/ruby/*/bin "$H"/.local/share/gem/ruby/*/bin; do
    if [[ -x "$d/pod" ]]; then
      export PATH="$d:$PATH"
      echo "▶︎ CocoaPods PATH (gem): $d" >&2
      break
    fi
  done
  shopt -u nullglob
  if [[ -d "$H/.rbenv/shims" ]]; then
    export PATH="$H/.rbenv/shims:$PATH"
  fi
  local SH="${SHELL:-/bin/zsh}"
  if [[ -x "$SH" ]]; then
    local pp
    pp="$("$SH" -l -c 'command -v pod' 2>/dev/null || true)"
    if [[ -n "$pp" && -x "$pp" ]]; then
      export PATH="$(dirname "$pp"):$PATH"
      echo "▶︎ CocoaPods PATH (from $SH -l): $pp" >&2
    fi
  fi
  if ! command -v pod >/dev/null 2>&1; then
    echo "error: CocoaPods (pod) not found. Try: brew install cocoapods" >&2
    echo "   or: sudo gem install cocoapods   (then ensure gem bin is on PATH)" >&2
    return 1
  fi
  pod --version >&2 || true
  return 0
}

ensure_cocoapods_on_path || exit 1

MAC_DEVELOPER_IDENTITY="${MAC_DEVELOPER_IDENTITY:-}"
SIGN_IDENTITY="$MAC_DEVELOPER_IDENTITY"
DO_NOTARIZE=0
DO_ZIP=0
INSTALL_APP=1
OPEN_APP=1
FULL_CLEAN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fast)      FULL_CLEAN=0; shift ;;
    --full-clean) FULL_CLEAN=1; shift ;;
    --sign)
      [[ $# -ge 2 && -n "$2" ]] || { echo "error: --sign requires a signing identity." >&2; exit 1; }
      SIGN_IDENTITY="$2"; shift 2 ;;
    --notarize)  DO_NOTARIZE=1; shift ;;
    --no-notarize) DO_NOTARIZE=0; shift ;;
    --zip)       DO_ZIP=1; shift ;;
    --no-install) INSTALL_APP=0; shift ;;
    --no-open)   OPEN_APP=0; shift ;;
    *) echo "unknown flag: $1" >&2; exit 1 ;;
  esac
done

if [[ "$DO_NOTARIZE" == "1" && -z "$SIGN_IDENTITY" ]]; then
  echo "error: --notarize requires a Developer ID signing identity (--sign)." >&2
  exit 1
fi

if [[ "${DELETE_FIX_BUILD_FULL_CLEAN:-}" == "1" ]]; then
  FULL_CLEAN=1
fi

if [[ "$FULL_CLEAN" == "1" ]]; then
  echo "▶︎ flutter clean (전체 클린 — 10분+ 걸릴 수 있음)"
  flutter clean >/dev/null
  flutter pub get
else
  echo "▶︎ 증분 빌드: flutter clean 생략 (코드만 바뀐 경우 훨씬 빠름)"
  echo "▌ 꼬이면: ./scripts/build_release.sh --full-clean"
  echo "▌ 수동으로 flutter clean 하지 마세요 — 스크립트가 한 번만 정리합니다."
fi

ICON_SET="$ROOT_DIR/macos/Runner/Assets.xcassets/AppIcon.appiconset"
if [[ -f "$ICON_SET/app_icon_1024.png" ]]; then
  echo "▶︎ macOS 아이콘 이미 있음 — 생성 생략 (강제: DELETE_FIX_REGENERATE_ICONS=1)"
  if [[ "${DELETE_FIX_REGENERATE_ICONS:-}" == "1" ]]; then
    bash "$ROOT_DIR/tools/generate_macos_app_icons.sh"
  fi
else
  echo "▶︎ generate macOS app icons (sky phone + checkmark)"
  bash "$ROOT_DIR/tools/generate_macos_app_icons.sh"
fi

if [[ ! -f "$ROOT_DIR/.dart_tool/package_config.json" ]]; then
  echo "▶︎ flutter pub get (.dart_tool 없음 — 중단된 빌드 복구)"
  flutter pub get
fi

BUILD_NUMBER="$(date +%y%m%d%H%M)"
BUILD_NAME="1.2.0"
echo "▶︎ flutter build macos --release ($BUILD_NAME+$BUILD_NUMBER)"

run_macos_release_build() {
  # --no-tree-shake-icons: avoids ConstFinder/IconTreeShaker failures after
  # `flutter clean` or corrupted .dart_tool (common on dev machines).
  flutter build macos --release \
    --build-name="$BUILD_NAME" \
    --build-number="$BUILD_NUMBER" \
    --no-tree-shake-icons
}

XC_DATA="$ROOT_DIR/$FLUTTER_BUILD_DIR_CONFIG/macos/Build/Intermediates.noindex"
set +e
run_macos_release_build
BUILD_EXIT=$?
set -e

if [[ "$BUILD_EXIT" != "0" ]]; then
	  echo "error: flutter build macos failed (exit $BUILD_EXIT); no other build or Xcode data was touched." >&2
	  echo "▌ 캐시 복구가 필요하면 ./scripts/build_release.sh --full-clean 으로 다시 실행하세요." >&2
  exit "$BUILD_EXIT"
fi

APP_SRC="$ROOT_DIR/$FLUTTER_BUILD_DIR_CONFIG/macos/Build/Products/Release/Delete Fix.app"
APP_DST="/Applications/Delete Fix.app"

if [[ ! -d "$APP_SRC" ]]; then
  echo "error: built app not found at $APP_SRC" >&2
  exit 1
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "▶︎ codesign with: $SIGN_IDENTITY"
  SIGNING_KEYCHAIN_ARGS=()
  if [[ -n "${CSC_KEYCHAIN:-}" ]]; then
    SIGNING_KEYCHAIN_ARGS=(--keychain "$CSC_KEYCHAIN")
  fi
  codesign --force --deep --options runtime --timestamp \
    --sign "$SIGN_IDENTITY" \
    "${SIGNING_KEYCHAIN_ARGS[@]}" \
    --entitlements macos/Runner/Release.entitlements \
    "$APP_SRC"
  codesign --verify --deep --strict --verbose=2 "$APP_SRC"
  codesign --verify --deep --strict --verbose=2 "$APP_SRC"
fi

if [[ "$DO_NOTARIZE" == "1" ]]; then
  TMP_ZIP="build/notarize.zip"
  /usr/bin/ditto -c -k --keepParent "$APP_SRC" "$TMP_ZIP"
  echo "▶︎ submitting for notarization (this can take a few minutes)…"
  if [[ -n "${NOTARYTOOL_PROFILE:-}" ]]; then
    xcrun notarytool submit "$TMP_ZIP" --keychain-profile "$NOTARYTOOL_PROFILE" --keychain "$CSC_KEYCHAIN" --wait
  else
    : "${APPLE_ID:?set APPLE_ID env var}"
    : "${APPLE_TEAM_ID:?set APPLE_TEAM_ID env var}"
    : "${APPLE_PASSWORD:?set APPLE_PASSWORD env var (app-specific password)}"
    xcrun notarytool submit "$TMP_ZIP" \
      --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_PASSWORD" --wait
  fi
  echo "▶︎ stapling…"
  xcrun stapler staple "$APP_SRC"
  xcrun stapler validate "$APP_SRC"
  spctl --assess --type execute --verbose=2 "$APP_SRC"
  rm -f "$TMP_ZIP"
fi

if [[ "$INSTALL_APP" == "1" ]]; then
echo "▶︎ installing to $APP_DST"

if pgrep -x "Delete Fix" >/dev/null 2>&1 &&
  [[ "${DELETE_FIX_SELF_BUILD:-}" != "1" ]]; then
  echo "error: Delete Fix is open. Quit it normally, then rerun this installer; the running app was left untouched." >&2
  exit 2
fi

APP_NEW="/Applications/.Delete Fix.app.new-${BUILD_NUMBER}"
if [[ -e "$APP_NEW" ]]; then
  echo "error: install staging path already exists: $APP_NEW" >&2
  exit 2
fi
ditto "$APP_SRC" "$APP_NEW"
codesign --verify --deep --strict --verbose=2 "$APP_NEW"

ROLLBACK_DIR="$HOME/Applications"
mkdir -p "$ROLLBACK_DIR"
APP_OLD=""
APP_STALE=""
APP_STALE_STAGE=""
APP_MOVED=0
APP_INSTALLED=0
INSTALL_SUCCEEDED=0
cleanup_install() {
  local result=$?
  if [[ "$INSTALL_SUCCEEDED" != "1" ]]; then
    if [[ "$APP_INSTALLED" == "1" && -e "$APP_DST" ]]; then rm -rf "$APP_DST"; fi
    if [[ "$APP_MOVED" == "1" && -e "$APP_OLD" ]]; then
      mv "$APP_OLD" "$APP_DST"
    fi
    if [[ -n "$APP_STALE_STAGE" && -e "$APP_STALE_STAGE" ]]; then
      mv "$APP_STALE_STAGE" "$APP_STALE"
    fi
  fi
  [[ ! -e "$APP_NEW" ]] || rm -rf "$APP_NEW"
  return "$result"
}
trap cleanup_install EXIT

if [[ -d "$APP_DST" ]]; then
  shopt -s nullglob
  ROLLBACKS=("$ROLLBACK_DIR"/"Delete Fix.rollback-"*.app)
  shopt -u nullglob
  if (( ${#ROLLBACKS[@]} > 1 )); then
    echo "error: multiple Delete Fix rollback bundles exist; review them before updating." >&2
    exit 2
  fi
  if (( ${#ROLLBACKS[@]} == 1 )); then
    APP_STALE="${ROLLBACKS[0]}"
    APP_STALE_STAGE="$ROLLBACK_DIR/.Delete Fix.rollback-retiring-${BUILD_NUMBER}.app"
    if [[ -e "$APP_STALE_STAGE" ]]; then
      echo "error: rollback staging path already exists: $APP_STALE_STAGE" >&2
      exit 2
    fi
    mv "$APP_STALE" "$APP_STALE_STAGE"
  fi

  OLD_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DST/Contents/Info.plist")
  OLD_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_DST/Contents/Info.plist")
  APP_OLD="$ROLLBACK_DIR/Delete Fix.rollback-${OLD_VERSION}+${OLD_BUILD}.app"
  if [[ -e "$APP_OLD" ]]; then
    echo "error: rollback destination already exists: $APP_OLD" >&2
    exit 2
  fi
  mv "$APP_DST" "$APP_OLD"
  APP_MOVED=1
fi

# The in-app self-build marks its own restart window explicitly. Its running
# process keeps using the loaded executable until it opens the verified bundle.
mv "$APP_NEW" "$APP_DST"
APP_INSTALLED=1
codesign --verify --deep --strict --verbose=2 "$APP_DST"
INSTALLED_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DST/Contents/Info.plist")
INSTALLED_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_DST/Contents/Info.plist")
[[ "$INSTALLED_VERSION" == "$BUILD_NAME" && "$INSTALLED_BUILD" == "$BUILD_NUMBER" ]]
if [[ -n "$APP_STALE_STAGE" ]]; then rm -rf "$APP_STALE_STAGE"; fi
INSTALL_SUCCEEDED=1
touch "$APP_DST"

fi

if [[ "$DO_ZIP" == "1" ]]; then
  OUT_ZIP="build/Delete-Fix.zip"
  /usr/bin/ditto -c -k --keepParent "$APP_SRC" "$OUT_ZIP"
  echo "▶︎ wrote $OUT_ZIP (send this zip to your Apple dev team for ad-hoc install)"
fi

if [[ "$INSTALL_APP" == "1" ]]; then
	  echo "✓ Installed: $APP_DST"
	  if [[ "$OPEN_APP" == "1" ]]; then
	    echo "▶︎ opening Delete Fix…"
	    open "$APP_DST"
	  else
	    echo "▌ Launch deferred until the installed bundle is verified."
	  fi
else
	  echo "✓ Build ready: $APP_SRC"
fi
