#!/bin/bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  bash install.command [--build-only]
  bash uninstall.command [--dry-run | --yes]

Install builds from source on this Mac and installs to ~/Applications.
Uninstall moves the Delete Fix app in ~/Applications to Trash and keeps its data.
EOF
}

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

bundle_id() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist"
}

require_delete_fix() {
  [[ -d "$1" && ! -L "$1" && "$(bundle_id "$1" 2>/dev/null)" == 'dev.rogan.deletefix' ]] ||
    fail "Expected a Delete Fix application bundle at: $1"
}

require_closed() {
  if /usr/bin/pgrep -x 'Delete Fix' >/dev/null; then
    fail 'Quit Delete Fix before installing or removing it.'
  fi
}

trash_bundle() {
  /usr/bin/osascript -l JavaScript - "$1" <<'JXA'
ObjC.import("Foundation");
function run(argv) {
  const error = Ref();
  const moved = $.NSFileManager.defaultManager.trashItemAtURLResultingItemURLError(
    $.NSURL.fileURLWithPath(argv[0]), null, error
  );
  if (!moved) throw Error(ObjC.unwrap(error[0].localizedDescription));
}
JXA
}

build_app() {
  local candidate
  cd "$(dirname "$0")/.."
  export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
  if [[ -n "${FLUTTER_ROOT:-}" ]]; then
    export PATH="$FLUTTER_ROOT/bin:$PATH"
  fi
  command -v flutter >/dev/null || fail 'Install Flutter and add its bin directory to PATH.'
  /usr/bin/xcrun --find xcodebuild >/dev/null || fail 'Install and set up Xcode.'
  command -v pod >/dev/null || fail 'Install CocoaPods and add pod to PATH.'

  local build_dir
  build_dir="$(flutter config --list | sed -n 's/^[[:space:]]*build-dir: //p')"
  build_dir="${build_dir:-build}"
  [[ "$build_dir" != '(Not set)' ]] || build_dir=build
  flutter pub get --enforce-lockfile >&2 || fail 'Could not resolve the locked Flutter dependencies.'
  flutter build macos --release --no-pub >&2 || fail 'The macOS build failed.'
  candidate="$build_dir/macos/Build/Products/Release/Delete Fix.app"
  require_delete_fix "$candidate"
  /usr/bin/codesign --verify --deep --strict "$candidate" || fail 'The built application failed signature verification.'
  printf '%s\n' "$(cd "$(dirname "$candidate")" && pwd)/Delete Fix.app"
}

[[ $# -le 2 ]] || fail 'Too many arguments. Run with --help.'
command_name="${1:-}"
option="${2:-}"
if [[ "$command_name" == '--help' || "$option" == '--help' ]]; then
  usage
  exit 0
fi
[[ "$(/usr/bin/uname -s)" == Darwin ]] || fail 'Delete Fix requires macOS.'
applications_dir="$HOME/Applications"
destination="$applications_dir/Delete Fix.app"

case "$command_name" in
  install)
    [[ -z "$option" || "$option" == '--build-only' ]] || fail 'Unknown install option. Run with --help.'
    if [[ "$option" == '--build-only' ]]; then
      build_app
      exit 0
    fi
    require_closed
    if [[ -e "$destination" || -L "$destination" ]]; then
      require_delete_fix "$destination"
    fi
    candidate="$(build_app)"
    require_closed
    /bin/mkdir -p "$applications_dir"
    stage="$(/usr/bin/mktemp -d "$applications_dir/.delete-fix-install.XXXXXX")"
    previous="$stage/previous/Delete Fix.app"
    cleanup_install() {
      if [[ -d "$previous" && ! -e "$destination" && ! -L "$destination" ]]; then
        /bin/mv -n "$previous" "$applications_dir/"
      fi
      if [[ -d "$previous" ]]; then
        printf 'Previous installation preserved at: %s\n' "$previous" >&2
      else
        /bin/rm -rf -- "$stage"
      fi
    }
    trap cleanup_install EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    /usr/bin/ditto "$candidate" "$stage/Delete Fix.app"
    /usr/bin/codesign --verify --deep --strict "$stage/Delete Fix.app"
    if [[ -e "$destination" || -L "$destination" ]]; then
      require_delete_fix "$destination"
      /bin/mkdir "$stage/previous"
      /bin/mv "$destination" "$previous"
    fi
    /bin/mv -n "$stage/Delete Fix.app" "$applications_dir/"
    [[ ! -e "$stage/Delete Fix.app" ]] || fail 'Destination changed during installation.'
    if [[ -d "$previous" ]]; then
      trash_bundle "$previous" || printf 'Could not move the previous copy to Trash.\n' >&2
    fi
    printf 'Installed: %s\n' "$destination"
    ;;
  uninstall)
    [[ -z "$option" || "$option" == '--dry-run' || "$option" == '--yes' ]] ||
      fail 'Unknown uninstall option. Run with --help.'
    if [[ ! -e "$destination" && ! -L "$destination" ]]; then
      printf 'No Delete Fix installation at %s\n' "$destination"
      exit 0
    fi
    require_delete_fix "$destination"
    if [[ "$option" == '--dry-run' ]]; then
      printf 'Would move to Trash: %s\n' "$destination"
      exit 0
    fi
    require_closed
    if [[ "$option" != '--yes' ]]; then
      [[ -t 0 ]] || fail 'Run interactively or pass --yes to move Delete Fix to Trash.'
      printf 'Move %s to Trash? [y/N] ' "$destination"
      read -r answer
      [[ "$answer" == 'y' || "$answer" == 'Y' ]] || exit 0
    fi
    require_delete_fix "$destination"
    trash_bundle "$destination"
    printf 'Moved Delete Fix to Trash. Settings and data were kept.\n'
    ;;
  *) usage >&2; exit 2 ;;
esac
