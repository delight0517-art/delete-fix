#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if pgrep -f '[/]Applications/Delete Fix.app/Contents/MacOS/Delete Fix' >/dev/null || \
  pgrep -f '[/]build/macos/Build/Products/Debug/Delete Fix.app/Contents/MacOS/Delete Fix' >/dev/null; then
  echo 'Quit the running Delete Fix app before starting Debug; only one app process is allowed.' >&2
  exit 2
fi

exec flutter run -d macos --dart-define=DELETE_FIX_HOT_RELOAD_SAFE_SESSION=true
