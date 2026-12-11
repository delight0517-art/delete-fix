#!/usr/bin/env bash
# Launch Delete Fix with in-app "memory safe" defaults (slower phone diagnostics
# polling; optional defer of first device scan). Does NOT reduce RAM used by
# flutter/xcodebuild — those are separate processes either way.
set -euo pipefail
export DELETE_FIX_LOW_MEMORY=1
open -a "Delete Fix"
