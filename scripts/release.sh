#!/bin/bash
# Builds the distributed Kovan: Developer ID signed, notarized and stapled, in a signed, notarized DMG
# (ADR-0007, ADR-0019). Runbook: release-signing (maintainer docs).
#
#   scripts/release.sh [--dry-run] [--no-updates] [--output DIR]
#
# Environment:
#   KOVAN_SIGN_IDENTITY   the signing identity, e.g. "Developer ID Application: Name (TEAMID)" (not for --dry-run)
#   KOVAN_NOTARY_PROFILE  the notarytool keychain profile (default: kovan-notary)
#   KOVAN_TEAM_ID         optional: the signature must carry this team identifier
#   KOVAN_NOTARY_KEYCHAIN optional: the keychain that holds the notarytool profile (CI); default: login
#
# --dry-run signs ad hoc and skips notarization: the whole chain runs without credentials (CI, local
# checks). Its DMG is not for distribution. A real release needs the update feed and key
# (scripts/update-feed.json, ADR-0020); --no-updates builds one without an updater on purpose.
# Every version needs its release notes in packaging/release-notes/<version>.md (ADR-0020); without them
# the script stops before building, in a dry run too, so CI reports it on the commit that sets the version.
# Output: DIR/Kovan-<version>.dmg and its .sha256 (default DIR: build/release).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT="$ROOT/build/release"
DRY_RUN=0
NO_UPDATES=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --no-updates) NO_UPDATES=1 ;;
    --output) OUTPUT="$2"; shift ;;
    *) echo "usage: $0 [--dry-run] [--no-updates] [--output DIR]" >&2; exit 2 ;;
  esac
  shift
done

PROFILE="${KOVAN_NOTARY_PROFILE:-kovan-notary}"
NOTARY=(--keychain-profile "$PROFILE")
[ -n "${KOVAN_NOTARY_KEYCHAIN:-}" ] && NOTARY+=(--keychain "$KOVAN_NOTARY_KEYCHAIN")
if [ "$DRY_RUN" = 1 ]; then
  IDENTITY="-"
  TIMESTAMP="--timestamp=none"
  # Ad hoc processes cannot load an ad hoc framework under library validation; see the file.
  ENTITLEMENTS="$ROOT/scripts/adhoc.entitlements"
else
  IDENTITY="${KOVAN_SIGN_IDENTITY:-}"
  [ -n "$IDENTITY" ] || { echo "release: set KOVAN_SIGN_IDENTITY (or use --dry-run)" >&2; exit 2; }
  TIMESTAMP="--timestamp"
  ENTITLEMENTS="$ROOT/App/Kovan.entitlements"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/kovan-release.XXXXXX")"
MOUNT="$WORK/mount"
# shellcheck disable=SC2329  # called by the EXIT trap below
cleanup() {
  [ -d "$MOUNT" ] && hdiutil detach "$MOUNT" -quiet 2>/dev/null || true
  rm -r "$WORK"
}
trap cleanup EXIT
step() { echo "==> $1"; }

# 0. The release notes of the version the project builds (MARKETING_VERSION, the same in every
#    configuration), before anything is built.
MARKETING="$(sed -n 's/.*MARKETING_VERSION = \([^;]*\);.*/\1/p' "$ROOT/Kovan.xcodeproj/project.pbxproj" | sort -u)"
[ "$(printf '%s\n' "$MARKETING" | wc -l | tr -d ' ')" = 1 ] && [ -n "$MARKETING" ] ||
  { echo "release: MARKETING_VERSION differs between configurations: $MARKETING" >&2; exit 1; }
[ -s "$ROOT/packaging/release-notes/$MARKETING.md" ] ||
  { echo "release: write the release notes of $MARKETING in packaging/release-notes/$MARKETING.md" >&2; exit 1; }

# 1. The bundle, as for local use (version, resources, helper, acknowledgements).
"$ROOT/scripts/make-app.sh" release "$WORK" >/dev/null
APP="$WORK/Kovan.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
step "Kovan $VERSION ($BUILD)$([ "$DRY_RUN" = 1 ] && echo ' — dry run: ad hoc, not notarized')"
FEED="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$APP/Contents/Info.plist" 2>/dev/null || true)"
if [ -z "$FEED" ]; then
  if [ "$DRY_RUN" = 0 ] && [ "$NO_UPDATES" = 0 ]; then
    echo "release: no update feed (scripts/update-feed.json): users of this version would never get updates." >&2
    echo "         Fill in feedURL and publicEDKey, or pass --no-updates on purpose." >&2
    exit 1
  fi
  echo "    no update feed: this build has no updater"
else
  echo "    update feed: $FEED"
fi

# 2. Inside out: Sparkle's helpers and framework, the hook, then the app. Hardened Runtime, secure
#    timestamp, no entitlement exceptions (Downloader.xpc keeps the entitlements Sparkle gave it).
step "Signing"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign() { codesign --force --sign "$IDENTITY" --options runtime "$TIMESTAMP" "$@"; }
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
codesign --force --sign "$IDENTITY" --options runtime "$TIMESTAMP" --identifier app.kovan.hook \
  "$APP/Contents/Helpers/kovan-hook"
codesign --force --sign "$IDENTITY" --options runtime "$TIMESTAMP" --identifier app.kovan.cli \
  "$APP/Contents/Helpers/bin/kovan"
# The simulator helper (ADR-0034): a bundle, so its identifier comes from its Info.plist; no entitlement.
sign "$APP/Contents/XPCServices/KovanSimulatorBridge.xpc"
codesign --force --sign "$IDENTITY" --options runtime "$TIMESTAMP" --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --strict --deep --verbose=1 "$APP"
if [ "$DRY_RUN" = 0 ]; then
  # The release carries no entitlement exception.
  [ -z "$(codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -o '<key>' || true)" ] ||
    { echo "release: the release app must not carry entitlements" >&2; exit 1; }
  details="$(codesign -dvv "$APP" 2>&1)"
  grep -q "^Authority=Developer ID Application:" <<<"$details" || { echo "release: not a Developer ID signature" >&2; exit 1; }
  grep -q "^Timestamp=" <<<"$details" || { echo "release: no secure timestamp" >&2; exit 1; }
  if [ -n "${KOVAN_TEAM_ID:-}" ]; then
    grep -q "^TeamIdentifier=$KOVAN_TEAM_ID$" <<<"$details" || { echo "release: team is not $KOVAN_TEAM_ID" >&2; exit 1; }
  fi
fi

# notarize FILE: submits and waits; prints Apple's log when the submission is not accepted.
notarize() {
  local result id status
  result="$(xcrun notarytool submit "$1" "${NOTARY[@]}" --wait --output-format json)"
  id="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' <<<"$result")"
  status="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["status"])' <<<"$result")"
  if [ "$status" != "Accepted" ]; then
    echo "release: notarization of $(basename "$1") ended with status $status" >&2
    xcrun notarytool log "$id" "${NOTARY[@]}" >&2 || true
    exit 1
  fi
  echo "    accepted: $(basename "$1") ($id)"
}

# 3. The app itself is notarized and stapled, so it opens offline after it is copied out of the DMG.
if [ "$DRY_RUN" = 0 ]; then
  step "Notarizing the app"
  ditto -c -k --keepParent "$APP" "$WORK/Kovan.zip"
  notarize "$WORK/Kovan.zip"
  xcrun stapler staple -q "$APP"
  xcrun stapler validate -q "$APP"
fi

# 4. The DMG: the app and a link to /Applications.
step "Building the DMG"
mkdir -p "$WORK/dmg" "$OUTPUT"
ditto "$APP" "$WORK/dmg/Kovan.app"
ln -s /Applications "$WORK/dmg/Applications"
DMG="$OUTPUT/Kovan-$VERSION.dmg"
hdiutil create -quiet -volname "Kovan $VERSION" -srcfolder "$WORK/dmg" -fs HFS+ -format UDZO -ov "$DMG"
codesign --force --sign "$IDENTITY" "$TIMESTAMP" "$DMG"
if [ "$DRY_RUN" = 0 ]; then
  step "Notarizing the DMG"
  notarize "$DMG"
  xcrun stapler staple -q "$DMG"
  xcrun stapler validate -q "$DMG"
fi

# 5. What a user gets: the DMG verifies, mounts, and holds a valid app.
step "Verifying"
hdiutil verify -quiet "$DMG"
mkdir -p "$MOUNT"
hdiutil attach "$DMG" -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" -quiet
codesign --verify --strict --deep "$MOUNT/Kovan.app"
[ -L "$MOUNT/Applications" ] || { echo "release: the DMG has no Applications link" >&2; exit 1; }
[ -x "$MOUNT/Kovan.app/Contents/Helpers/kovan-hook" ] || { echo "release: kovan-hook missing" >&2; exit 1; }
[ -x "$MOUNT/Kovan.app/Contents/Helpers/bin/kovan" ] || { echo "release: the kovan CLI is missing" >&2; exit 1; }
[ -x "$MOUNT/Kovan.app/Contents/XPCServices/KovanSimulatorBridge.xpc/Contents/MacOS/KovanSimulatorBridge" ] ||
  { echo "release: the simulator helper is missing" >&2; exit 1; }
[ -s "$MOUNT/Kovan.app/Contents/Resources/Acknowledgements.txt" ] || { echo "release: acknowledgements missing" >&2; exit 1; }
[ -d "$MOUNT/Kovan.app/Contents/Frameworks/Sparkle.framework" ] || { echo "release: Sparkle.framework missing" >&2; exit 1; }
# The app must start: dyld loads every framework (library validation included). The demo workspace
# with a snapshot exits by itself after a few seconds and touches no user data.
SNAPSHOT="$WORK/launch.png"
KOVAN_DEMO=1 KOVAN_SNAPSHOT="$SNAPSHOT" KOVAN_DATA_DIR="$WORK/data" "$MOUNT/Kovan.app/Contents/MacOS/Kovan" >/dev/null 2>"$WORK/launch.log" ||
  { echo "release: the app does not start:" >&2; head -5 "$WORK/launch.log" >&2; exit 1; }
[ -s "$SNAPSHOT" ] || { echo "release: the app started but drew no window" >&2; exit 1; }
if [ "$DRY_RUN" = 0 ]; then
  spctl --assess --type execute --verbose=2 "$MOUNT/Kovan.app"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
fi
hdiutil detach "$MOUNT" -quiet

(cd "$OUTPUT" && shasum -a 256 "$(basename "$DMG")" >"$(basename "$DMG").sha256")
step "Done: $DMG"
cat "$DMG.sha256"
[ "$DRY_RUN" = 1 ] && echo "    (dry run — ad hoc signed, not notarized: not for distribution)"
exit 0
