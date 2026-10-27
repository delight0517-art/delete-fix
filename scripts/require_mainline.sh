#!/usr/bin/env bash
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
BRANCH="$(git -C "$ROOT" branch --show-current)"
WORKTREES="$(git -C "$ROOT" worktree list --porcelain | awk '/^worktree / { count++ } END { print count + 0 }')"

if [[ "$BRANCH" != main || "$WORKTREES" != 1 ]]; then
  echo "Delete Fix changes must be integrated in the single main checkout (branch=$BRANCH, worktrees=$WORKTREES)." >&2
  exit 1
fi
