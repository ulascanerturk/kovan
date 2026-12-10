#!/bin/sh
# Stands in for `kovan-hook` while hook payloads are recorded (scripts/record-hook-fixtures.sh).
#
# Kovan's hook entries call `"${KOVAN_HOOK:-true}" <agent> <Event> [options]`; pointing KOVAN_HOOK at this
# script records what a real CLI sends without changing its configuration:
#
#   hook-recorder.sh <agent> <Event> [--decision-timeout <ms>] [--chain <status line command>]
#
# Standard input is written to $KOVAN_RECORD_DIR/<seconds>.<pid>.<agent>.<Event>.json. Nothing is printed
# for a hook, so the CLI also shows what it does when the hook gives no decision; for the status line a
# short marker is printed, so it is visible that recording is on. The exit status is always 0.

agent="${1:-unknown}"
event="${2:-unknown}"
dir="${KOVAN_RECORD_DIR:-}"

if [ -n "$dir" ] && [ -d "$dir" ] && [ -w "$dir" ]; then
  umask 077
  cat >"$dir/$(date +%s).$$.$agent.$event.json" 2>/dev/null
else
  cat >/dev/null 2>&1
fi

if [ "$event" = "StatusLine" ]; then
  printf '%s\n' "● Kovan hook kaydı"
fi
exit 0
