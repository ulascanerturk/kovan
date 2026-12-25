#!/bin/bash
# The performance gate (ADR-0037): builds an older version and this tree, measures both in turns on this
# machine and fails when this tree is more than 20 % slower, or larger, in two rounds in a row. On a quiet Mac
# the targets of design §4.2 are judged as well.
#
#   scripts/perf-gate.sh [--base REVISION] [options of `scripts/perf.py gate`]
#
# The base is `main`; on `main` itself, without changes, the commit before. A built base is kept in
# .build/perf-base/<commit>/ and used again.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BASE=""
if [ "${1:-}" = "--base" ]; then
  BASE="${2:?--base needs a revision}"
  shift 2
fi
# A first push has no version before it: GitHub then sends zeros. An unknown commit (a rewritten branch) counts
# the same.
if [ -n "$BASE" ] && ! git rev-parse --verify --quiet "$BASE^{commit}" >/dev/null; then
  echo "perf-gate: $BASE is not in this repository; comparing with the commit before this one"
  BASE="HEAD~1"
fi
if [ -z "$BASE" ]; then
  BASE=main
  if [ "$(git rev-parse main)" = "$(git rev-parse HEAD)" ] && git diff --quiet HEAD --; then BASE="HEAD~1"; fi
fi
COMMIT="$(git rev-parse --verify "$BASE^{commit}")"
KEPT="$ROOT/.build/perf-base/$COMMIT"

if [ ! -x "$KEPT/Kovan" ]; then
  echo "==> Building the base $(git log -1 --format='%h %s' "$COMMIT")"
  TREE="$(mktemp -d "${TMPDIR:-/tmp}/kovan-perf-base.XXXXXX")"
  trap 'git worktree remove --force "$TREE" 2>/dev/null || true' EXIT
  git worktree add --quiet --detach "$TREE" "$COMMIT"
  swift build -c release --package-path "$TREE" --product Kovan >"$TREE/build.log" 2>&1 || {
    grep -E "error:" "$TREE/build.log" | head -20
    echo "perf-gate: the base does not build" >&2
    exit 2
  }
  PRODUCTS="$(swift build -c release --package-path "$TREE" --show-bin-path)"
  # The binary finds its resource bundles and Sparkle beside itself.
  mkdir -p "$KEPT.part"
  for product in "$PRODUCTS"/*.bundle "$PRODUCTS/Sparkle.framework" "$PRODUCTS/Kovan"; do
    if [ -e "$product" ]; then cp -R "$product" "$KEPT.part/"; fi  # versions before 0.1 had no Sparkle
  done
  mv "$KEPT.part" "$KEPT"
fi

echo "==> Building this tree"
LOG="$ROOT/.build/perf-head.log"
swift build -c release --product Kovan >"$LOG" 2>&1 || {
  grep -E "error:" "$LOG" | head -20
  echo "perf-gate: this tree does not build" >&2
  exit 1
}
# Copied as well: both builds then start from the same kind of place.
HEAD_COPY="$ROOT/.build/perf-head"
PRODUCTS="$(swift build -c release --show-bin-path)"
mkdir -p "$HEAD_COPY"
rsync -a --delete --include='/*.bundle' --include='/*.bundle/**' --include='/Sparkle.framework' \
  --include='/Sparkle.framework/**' --include='/Kovan' --exclude='*' "$PRODUCTS/" "$HEAD_COPY/"

# Not exec: the trap above still has to run.
python3 "$ROOT/scripts/perf.py" gate --base "$KEPT/Kovan" --head "$HEAD_COPY/Kovan" "$@"
