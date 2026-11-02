#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FEATURE="${1:-}"
ACTION="${2:-}"

usage() {
  echo "Usage: $0 <feature-package> <test|analyze|verify>" >&2
  exit 2
}

[[ "$FEATURE" =~ ^[a-z][a-z0-9_]*$ ]] || usage
[[ "$ACTION" == test || "$ACTION" == analyze || "$ACTION" == verify ]] || usage
PACKAGE="$ROOT/packages/$FEATURE"
[[ -f "$PACKAGE/pubspec.yaml" ]] || { echo "Unknown feature package: $FEATURE" >&2; exit 2; }

run_test() {
  [[ -d "$PACKAGE/test" ]] || { echo "No feature tests: $FEATURE" >&2; return 2; }
  (cd "$ROOT" && dart run melos exec --scope="$FEATURE" -- flutter test --no-pub test)
}

run_analyze() {
  (cd "$ROOT" && dart run melos exec --scope="$FEATURE" -- dart analyze .)
}

case "$ACTION" in
  test) run_test ;;
  analyze) run_analyze ;;
  verify) run_analyze; run_test ;;
esac
