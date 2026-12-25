#!/bin/bash
# Measures the performance targets (NFR-01 … NFR-07, design §4.2) on a release build of this tree and says
# which are met. The numbers are warm launches; a cold start after a reboot is measured with --app right after
# logging in, before Kovan was started once (runbook "manual-verification", step 58).
#
#   scripts/measure-nfr.sh [--runs N] [--json FILE]          builds, then measures
#   scripts/measure-nfr.sh --app BINARY [--runs N] [...]     measures a binary that is already built
#
# What is measured and how: scripts/perf.py (ADR-0037).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case " $* " in
  *" --app "*) exec python3 "$ROOT/scripts/perf.py" measure "$@" ;;
esac
echo "==> Building (release)"
swift build -c release --package-path "$ROOT" --product Kovan >/dev/null
exec python3 "$ROOT/scripts/perf.py" measure \
  --app "$(swift build -c release --package-path "$ROOT" --show-bin-path)/Kovan" "$@"
