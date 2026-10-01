#!/usr/bin/env bash
# Build and install Delete Fix on this Mac.
#
# • Icons are generated into AppIcon.appiconset before compile (fixes blank Dock icon).
# • The app is always installed to a fixed path: /Applications/Delete Fix.app
#   Every rebuild replaces that bundle — any Finder alias or symlink that points
#   there always opens the newest build (no "version 2 vs version 3" drift).
# • Desktop shortcuts (all point at /Applications/Delete Fix.app — newest build):
#     • Delete Fix · 1.2.0+BUILD        ← primary; name + version (always refreshed)
#     • Delete Fix (Mac version)
#     • Delete Fix (iPhone version)   ← same app; label reminds you it drives phone tools
#     • v1.DeleteFix.YY.MM.DD.HH.MM   dated audit trail
#
# Daily use: open from Applications or the Desktop alias — do NOT use
# `flutter run -d macos` for everyday launching (closing the Terminal can quit
# the debug session). Use: open -a "/Applications/Delete Fix.app"
#
# Optional flags:
#   --fast        default — skip `flutter clean`, keep macOS build cache (minutes faster)
#   --full-clean  cold build — `flutter clean` then release (use when compile cache is wrong)
#   --sign "Developer ID Application: Your Name (TEAMID)"
#     Uses the shared app-signing-2026 keychain by default.
#   --notarize  enabled by default; uses NOTARYTOOL_PROFILE
#   --zip       (also produce build/Delete-Fix.zip for distribution)
#   --no-install (build and notarize without replacing the running app)
#
# Env: DELETE_FIX_BUILD_FULL_CLEAN=1  same as --full-clean
#
# Usage:
#   ./scripts/build_release.sh
#   ./scripts/build_release.sh --full-clean
#   ./scripts/build_release.sh --sign "Developer ID Application: Rogan (XXXXXXXXXX)" --notarize --zip

set -euo pipefail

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
source "${APPLE_SIGNING_ENV:-$HOME/appDev/tools/apple-signing.env}"
python3 "$HOME/appDev/tools/check-apple-signing.py"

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

SIGN_IDENTITY="${MAC_DEVELOPER_IDENTITY:-}"
DO_NOTARIZE=1
DO_ZIP=0
INSTALL_APP=1
FULL_CLEAN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fast)      FULL_CLEAN=0; shift ;;
    --full-clean) FULL_CLEAN=1; shift ;;
    --sign)      SIGN_IDENTITY="$2"; shift 2 ;;
    --notarize)  DO_NOTARIZE=1; shift ;;
    --zip)       DO_ZIP=1; shift ;;
    --no-install) INSTALL_APP=0; shift ;;
    *) echo "unknown flag: $1" >&2; exit 1 ;;
  esac
done

if [[ "$SIGN_IDENTITY" != "$MAC_DEVELOPER_IDENTITY" ]]; then
  echo "error: releases must use the shared Developer ID Application identity." >&2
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
echo "▶︎ flutter build macos --release (build $BUILD_NUMBER)"

run_macos_release_build() {
  # --no-tree-shake-icons: avoids ConstFinder/IconTreeShaker failures after
  # `flutter clean` or corrupted .dart_tool (common on dev machines).
  flutter build macos --release \
    --build-name=1.2.0 \
    --build-number="$BUILD_NUMBER" \
    --no-tree-shake-icons
}

XC_DATA="$ROOT_DIR/build/macos/Build/Intermediates.noindex"
set +e
run_macos_release_build
BUILD_EXIT=$?
set -e

if [[ "$BUILD_EXIT" != "0" ]]; then
  echo "▶︎ 빌드 실패 → Xcode 중간 산출물 정리 + pub get 후 한 번 더 시도"
  pkill -9 -f "xcodebuild.*17AppDelete" 2>/dev/null || true
  rm -rf "$XC_DATA"
  flutter pub get
  sleep 5
  set +e
  run_macos_release_build
  BUILD_EXIT=$?
  set -e
fi

if [[ "$BUILD_EXIT" != "0" ]]; then
  echo "error: flutter build macos failed (exit $BUILD_EXIT)" >&2
  exit "$BUILD_EXIT"
fi

APP_SRC="build/macos/Build/Products/Release/Delete Fix.app"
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
  python3 "$HOME/appDev/tools/check-apple-signing.py" "$APP_SRC"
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

# Kill any *previously running* Delete Fix processes before swapping the
# binary. Without this, `cp -R` replaces the on-disk .app but the old
# process keeps running in RAM (5 zombie processes was the observed
# steady state for the developer's Mac on 2026-05-21). The user then
# sees a stale version label and thinks the build didn't take.
#
# Strategy:
#   1) pgrep all `Delete Fix` processes
#   2) AppleScript-quit first (graceful) so the app saves prefs/state
#   3) kill -9 anything still alive after a short grace period
#   4) THEN replace the bundle
echo "▶︎ quitting any running Delete Fix processes (zombie sweep)"
DF_PIDS=$(pgrep -fl "/Applications/Delete Fix.app/Contents/MacOS/Delete Fix" 2>/dev/null | awk '{print $1}' || true)
if [[ -n "$DF_PIDS" ]]; then
  echo "▌  found running PIDs: $(echo "$DF_PIDS" | tr '\n' ' ')"
  # Graceful quit via AppleScript — preserves SharedPreferences write.
  osascript -e 'tell application "Delete Fix" to quit' 2>/dev/null || true
  # Give it up to 4s to exit cleanly.
  for _ in 1 2 3 4; do
    sleep 1
    STILL=$(pgrep -fl "/Applications/Delete Fix.app/Contents/MacOS/Delete Fix" 2>/dev/null | awk '{print $1}' || true)
    [[ -z "$STILL" ]] && break
  done
  STILL=$(pgrep -fl "/Applications/Delete Fix.app/Contents/MacOS/Delete Fix" 2>/dev/null | awk '{print $1}' || true)
  if [[ -n "$STILL" ]]; then
    echo "▌  force-killing stragglers: $(echo "$STILL" | tr '\n' ' ')"
    # shellcheck disable=SC2086
    kill -9 $STILL 2>/dev/null || true
    sleep 1
  fi
  echo "▌  ✓ all prior Delete Fix processes ended"
else
  echo "▌  (no prior Delete Fix process running)"
fi

rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"
# Touch the bundle so Finder/Launch Services notices the change immediately.
touch "$APP_DST"

# Versioned primary alias (always points at newest /Applications install).
PUB_VER="$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/^version:[[:space:]]*//; s/"//g; s/'\''//g' | tr -d '[:space:]')"
DESKTOP_LATEST_NAME="Delete Fix · ${PUB_VER}"

# Dated audit alias (optional trail): v1.DeleteFix.YY.MM.DD.HH.MM
YY="$(date +%y)"
MM="$(date +%m)"
DD="$(date +%d)"
HH="$(date +%H)"
MIN="$(date +%M)"
DESKTOP_ALIAS_NAME="v1.DeleteFix.${YY}.${MM}.${DD}.${HH}.${MIN}"

# Delete Fix in-app self-build may lack Desktop write access (sandbox) — never fail install.
safe_rm_desktop_item() {
  local path="$1"
  [[ -e "$path" ]] || return 0
  if rm -rf "$path" 2>/dev/null; then return 0; fi
  echo "▌ ⚠ Desktop 항목 삭제 생략 (권한): $(basename "$path")"
  return 0
}

echo "▶︎ Desktop shortcuts → $APP_DST"
echo "   · $DESKTOP_LATEST_NAME (최신 빌드 — 이름+버전)"
echo "   · Delete Fix (Mac version) / Delete Fix (iPhone version)"
echo "   · $DESKTOP_ALIAS_NAME (날짜 기록)"
shopt -s nullglob
for f in "$HOME/Desktop"/v1.DeleteFix.*; do
  safe_rm_desktop_item "$f"
done
shopt -u nullglob
for label in "Delete Fix (Mac version)" "Delete Fix (iPhone version)"; do
  safe_rm_desktop_item "$HOME/Desktop/$label"
done
# Legacy + previous versioned aliases
safe_rm_desktop_item "$HOME/Desktop/Delete Fix"
shopt -s nullglob
for f in "$HOME/Desktop"/Delete\ Fix\ ·*; do
  safe_rm_desktop_item "$f"
done
shopt -u nullglob

if ! osascript <<EOF
tell application "Finder"
  set desktopFolder to POSIX file "$HOME/Desktop"
  set appPosix to POSIX file "$APP_DST"

  make alias file to appPosix at desktopFolder
  set name of result to "$DESKTOP_LATEST_NAME"

  make alias file to appPosix at desktopFolder
  set name of result to "Delete Fix (Mac version)"

  make alias file to appPosix at desktopFolder
  set name of result to "Delete Fix (iPhone version)"

  make alias file to appPosix at desktopFolder
  set name of result to "$DESKTOP_ALIAS_NAME"
end tell
EOF
then
  echo "▌ ⚠ Desktop 바로가기 생성 생략 (Finder 권한). /Applications/Delete Fix.app 은 설치됨."
fi

fi

if [[ "$DO_ZIP" == "1" ]]; then
  OUT_ZIP="build/Delete-Fix.zip"
  /usr/bin/ditto -c -k --keepParent "$APP_SRC" "$OUT_ZIP"
  echo "▶︎ wrote $OUT_ZIP (send this zip to your Apple dev team for ad-hoc install)"
fi

if [[ "$INSTALL_APP" == "1" ]]; then
  echo "✓ Done. Launch: Applications, Desktop (${DESKTOP_LATEST_NAME}), or Spotlight."
  echo "▶︎ opening Delete Fix…"
  open "$APP_DST"
else
  echo "✓ Notarized artifact ready: $APP_SRC"
fi
