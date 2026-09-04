#!/usr/bin/env bash
# Generate all PNG sizes for macOS AppIcon.appiconset from the vector-style master.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT/macos/Runner/Assets.xcassets/AppIcon.appiconset"
MASTER="$ROOT/build/deletefix_icon_master.png"

mkdir -p "$ROOT/build"
cd "$ROOT"

if ! python3 -c "import PIL" 2>/dev/null; then
  echo "error: Pillow is required. Install with: pip3 install Pillow" >&2
  exit 1
fi

python3 "$ROOT/tools/make_icon.py" "$MASTER"

for px in 16 32 64 128 256 512 1024; do
  sips -z "$px" "$px" "$MASTER" --out "$DEST/app_icon_${px}.png" >/dev/null
done

echo "✓ App icons written to AppIcon.appiconset (16–1024)"
