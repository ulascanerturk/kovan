#!/bin/bash
# Measures three of the non-functional targets on the release build, in a temporary directory:
#
#   NFR-02  launch → first shell prompt            target < 400 ms
#   NFR-03  new tab: request → running process     target < 60 ms
#   NFR-05  memory per idle session, 10,000 lines  target < 25 MB
#
# The numbers are warm launches (the binary is in the file cache); a cold start after a reboot is
# slower and has to be measured by hand. The user's home, CLI configuration and Kovan data are not
# touched; ZDOTDIR is cleared so the shells read the temporary home.
#
#   scripts/measure-nfr.sh [runs, default 5] [directory to keep the results in]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUNS="${1:-5}"
WORK="${2:-$(mktemp -d "${TMPDIR:-/tmp}/kovan-nfr.XXXXXX")}"
mkdir -p "$WORK/home"

echo "==> Building (release)"
swift build -c release --package-path "$ROOT" --product Kovan >/dev/null
APP="$(swift build -c release --package-path "$ROOT" --show-bin-path)/Kovan"

# The shell tells when its first prompt is drawn and can fill the scrollback.
cat >"$WORK/home/.zshrc" <<'EOF'
PS1='%~ %# '
zmodload zsh/datetime
if [[ -n ${MEASURE_MARK:-} ]]; then
  __measure_first_prompt() { [[ -e $MEASURE_MARK ]] || print -r -- $EPOCHREALTIME >$MEASURE_MARK }
  precmd_functions+=(__measure_first_prompt)
fi
[[ -n ${MEASURE_FILL:-} ]] && seq 1 $MEASURE_FILL
EOF

# launch <run directory> [NAME=value ...] — starts the app, prints its pid; the start time is in <dir>/start.
launch() {
  local dir="$1"
  shift
  mkdir -p "$dir"
  (
    cd "$dir"
    env -u ZDOTDIR HOME="$WORK/home" KOVAN_DATA_DIR="$dir/data" START_FILE="$dir/start" APP="$APP" "$@" \
      /bin/zsh -f -c 'zmodload zsh/datetime; print -r -- $EPOCHREALTIME >"$START_FILE"; exec "$APP"' \
      >"$dir/app.log" 2>&1 &
    echo $!
  )
}

wait_for() { # wait_for <file> <tenths of a second>
  for _ in $(seq 1 "$2"); do
    [ -s "$1" ] && return 0
    sleep 0.1
  done
  return 1
}

stats() { # reads numbers on stdin, prints "median … · min … · max … (n)"
  sort -n | awk '{ v[NR] = $1 } END {
    if (NR == 0) { print "no samples"; exit }
    m = (NR % 2) ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2
    printf "median %.1f · min %.1f · max %.1f (n=%d)\n", m, v[1], v[NR], NR }'
}

echo "==> NFR-02 launch → first prompt, and NFR-03 new tab ($RUNS runs)"
: >"$WORK/launch.txt"
: >"$WORK/spawn.txt"
for run in $(seq 1 "$RUNS"); do
  dir="$WORK/launch-$run"
  pid="$(launch "$dir" MEASURE_MARK="$dir/prompt" KOVAN_TIMING="$dir/timing" KOVAN_AUTOSTART_SHELLS=10)"
  if wait_for "$dir/prompt" 100; then
    awk -v a="$(cat "$dir/start")" -v b="$(cat "$dir/prompt")" 'BEGIN { printf "%.1f\n", (b - a) * 1000 }' >>"$WORK/launch.txt"
  else
    echo "  run $run: no prompt within 10 s"
  fi
  sleep 1.5
  [ -f "$dir/timing" ] && awk '$1 == "spawn" { print $2 }' "$dir/timing" >>"$WORK/spawn.txt"
  kill "$pid" 2>/dev/null || true
  sleep 0.5
done
echo "  NFR-02 launch → first prompt (ms, target < 400): $(stats <"$WORK/launch.txt")"
echo "  NFR-03 new tab (ms, target < 60):                $(stats <"$WORK/spawn.txt")"

echo "==> NFR-05 memory per idle session with 10,000 lines of scrollback"
rss() { # rss <sessions> — resident memory of the app in KB with that many idle shell tabs
  local dir="$WORK/memory-$1"
  local pid
  pid="$(launch "$dir" MEASURE_FILL=10000 KOVAN_AUTOSTART_SHELLS="$1")"
  sleep 8
  ps -o rss= -p "$pid" | tr -d ' '
  kill "$pid" 2>/dev/null || true
  sleep 0.5
}
ONE="$(rss 1)"
ELEVEN="$(rss 11)"
awk -v a="$ONE" -v b="$ELEVEN" 'BEGIN {
  printf "  app with 1 session: %.1f MB · with 11 sessions: %.1f MB\n", a / 1024, b / 1024
  printf "  NFR-05 per additional idle session (MB, target < 25): %.1f\n", (b - a) / 10240 }'

echo "==> Results in $WORK"
