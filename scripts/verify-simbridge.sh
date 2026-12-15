#!/usr/bin/env bash
# Checks the simulator helper against a real iOS simulator (ADR-0034, design 15.16): the check to repeat
# with every new Xcode, before its version is added to the helper's verified versions.
#
#   scripts/verify-simbridge.sh [simulator udid]
#
# Builds the helper and the check tool, puts them in a throwaway app bundle (an XPC service is only
# found inside one), signs it for local use with the Hardened Runtime, boots the simulator without a
# window if it is not running, and drives it through Kovan's side of the bridge: surface, drag, home
# button, typing. Pictures of each step are left in the output directory to look at. A simulator this
# script booted is shut down again. Needs Xcode with an iOS runtime; touches nothing of Kovan's data.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOL="$ROOT/Tools/kovan-simbridge"
UDID="${1:-}"

if [ -z "$UDID" ]; then
  UDID="$(xcrun simctl list devices available --json | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
phones = [d for runtime, entries in devices.items() if ".iOS-" in runtime for d in entries if "iPhone" in d["name"]]
booted = [d for d in phones if d["state"] == "Booted"]
print((booted or phones or [{"udid": ""}])[0]["udid"])')"
fi
[ -n "$UDID" ] || { echo "no iOS simulator found: install an iOS runtime in Xcode" >&2; exit 2; }

echo "==> Building the helper and the check tool"
swift build -c release --package-path "$TOOL" --product kovan-simbridge 2>&1 | tail -1
swift build -c release --package-path "$TOOL" --product simbridge-check 2>&1 | tail -1
BIN="$(swift build -c release --package-path "$TOOL" --show-bin-path)"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/kovan-simbridge.XXXXXX")"
APP="$WORK/SimBridgeCheck.app"
SERVICE="$APP/Contents/XPCServices/KovanSimulatorBridge.xpc"
mkdir -p "$APP/Contents/MacOS" "$SERVICE/Contents/MacOS" "$WORK/pictures"
cp "$BIN/simbridge-check" "$APP/Contents/MacOS/simbridge-check"
cp "$BIN/kovan-simbridge" "$SERVICE/Contents/MacOS/KovanSimulatorBridge"
cp "$TOOL/Info.plist" "$SERVICE/Contents/Info.plist"
cat >"$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.kovan.simbridge-check</string>
  <key>CFBundleExecutable</key><string>simbridge-check</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleName</key><string>SimBridgeCheck</string>
</dict></plist>
PLIST
# Local signature with the Hardened Runtime and no entitlement: as the app ships (library validation on).
codesign --force --sign - --options runtime "$SERVICE" 2>/dev/null
codesign --force --sign - --options runtime "$APP" 2>/dev/null

BOOTED_HERE=0
if ! xcrun simctl list devices booted | grep -q "$UDID"; then
  echo "==> Booting $UDID without a window"
  xcrun simctl boot "$UDID"
  xcrun simctl bootstatus "$UDID" >/dev/null
  BOOTED_HERE=1
  sleep 5
fi

echo "==> Xcode $(xcodebuild -version | tr '\n' ' ')"
STATUS=0
"$APP/Contents/MacOS/simbridge-check" "$UDID" "$WORK/pictures" || STATUS=$?
[ "$BOOTED_HERE" = 1 ] && xcrun simctl shutdown "$UDID"
echo "pictures: $WORK/pictures"
exit "$STATUS"
