#!/bin/bash
# Builds Kovan with SwiftPM and assembles a runnable Kovan.app (ADR-0014).
#
#   scripts/make-app.sh [debug|release] [output directory]
#
# The bundle is ad-hoc signed for local use. scripts/release.sh builds the distributed bundle from it,
# signs it with Developer ID, notarizes it and wraps it in a DMG (ADR-0019).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${1:-release}"
OUTPUT="${2:-$ROOT/build}"
# Version and build number have one source: the Xcode project (MARKETING_VERSION, CURRENT_PROJECT_VERSION).
project_setting() {
  local values
  values="$(sed -n "s/^[[:space:]]*$1 = \([^;]*\);/\1/p" "$ROOT/Kovan.xcodeproj/project.pbxproj" | sort -u)"
  if [ -z "$values" ] || [ "$(wc -l <<<"$values")" -ne 1 ]; then
    echo "make-app: $1 must have exactly one value in Kovan.xcodeproj" >&2
    exit 1
  fi
  echo "$values"
}
VERSION="$(project_setting MARKETING_VERSION)"
BUILD_NUMBER="$(project_setting CURRENT_PROJECT_VERSION)"
APP="$OUTPUT/Kovan.app"

case "$CONFIGURATION" in
  debug|release) ;;
  *) echo "usage: $0 [debug|release] [output directory]" >&2; exit 2 ;;
esac

echo "==> Building Kovan ($CONFIGURATION)"
swift build -c "$CONFIGURATION" --package-path "$ROOT" --product Kovan
echo "==> Building kovan-hook (release)"
swift build -c release --package-path "$ROOT/Tools/kovan-hook"
echo "==> Building the kovan CLI (release)"
swift build -c release --package-path "$ROOT/Tools/kovan-cli" --product kovan
echo "==> Building the simulator helper (release)"
swift build -c release --package-path "$ROOT/Tools/kovan-simbridge" --product kovan-simbridge

PRODUCTS="$(swift build -c "$CONFIGURATION" --package-path "$ROOT" --show-bin-path)"
HOOK="$(swift build -c release --package-path "$ROOT/Tools/kovan-hook" --show-bin-path)/kovan-hook"
CLI="$(swift build -c release --package-path "$ROOT/Tools/kovan-cli" --show-bin-path)/kovan"
SIMBRIDGE="$(swift build -c release --package-path "$ROOT/Tools/kovan-simbridge" --show-bin-path)/kovan-simbridge"

echo "==> Assembling $APP"
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/kovan-app.XXXXXX")"
BUNDLE="$STAGING/Kovan.app"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources" "$BUNDLE/Contents/Helpers/bin" "$BUNDLE/Contents/Frameworks"
cp "$PRODUCTS/Kovan" "$BUNDLE/Contents/MacOS/Kovan"
# Search paths of the build machine (build directory, toolchain) are of no use in the app and would
# publish its directory layout; only the system Swift runtime and the app's own Frameworks stay.
otool -l "$BUNDLE/Contents/MacOS/Kovan" | awk '/cmd LC_RPATH/ {getline; getline; print $2}' | while read -r rpath; do
  case "$rpath" in
    /usr/lib/swift | @executable_path/* | @loader_path*) ;;
    *) install_name_tool -delete_rpath "$rpath" "$BUNDLE/Contents/MacOS/Kovan" 2>/dev/null ;;
  esac
done
# Sparkle (ADR-0020), with its symbolic links intact.
ditto "$PRODUCTS/Sparkle.framework" "$BUNDLE/Contents/Frameworks/Sparkle.framework"
cp "$HOOK" "$BUNDLE/Contents/Helpers/kovan-hook"
# The `kovan` CLI on its own in bin/: sessions get this directory at the end of their PATH (ADR-0025).
cp "$CLI" "$BUNDLE/Contents/Helpers/bin/kovan"
# The simulator helper (ADR-0034): an XPC service, which launchd only finds under XPCServices.
XPC="$BUNDLE/Contents/XPCServices/KovanSimulatorBridge.xpc"
mkdir -p "$XPC/Contents/MacOS"
cp "$SIMBRIDGE" "$XPC/Contents/MacOS/KovanSimulatorBridge"
cp "$ROOT/Tools/kovan-simbridge/Info.plist" "$XPC/Contents/Info.plist"
# SwiftPM looks for each package's resource bundle in the app's Resources directory.
for resources in "$PRODUCTS"/*.bundle; do
  [ -e "$resources" ] && cp -R "$resources" "$BUNDLE/Contents/Resources/"
done

# App icon: iconutil names mapped onto the asset catalog PNGs (same sources as AppIcon.appiconset).
ICONSET="$STAGING/AppIcon.iconset"
ICON_SRC="$ROOT/App/Assets.xcassets/AppIcon.appiconset"
mkdir -p "$ICONSET"
cp "$ICON_SRC/icon_16.png"   "$ICONSET/icon_16x16.png"
cp "$ICON_SRC/icon_32.png"   "$ICONSET/icon_16x16@2x.png"
cp "$ICON_SRC/icon_32.png"   "$ICONSET/icon_32x32.png"
cp "$ICON_SRC/icon_64.png"   "$ICONSET/icon_32x32@2x.png"
cp "$ICON_SRC/icon_128.png"  "$ICONSET/icon_128x128.png"
cp "$ICON_SRC/icon_256.png"  "$ICONSET/icon_128x128@2x.png"
cp "$ICON_SRC/icon_256.png"  "$ICONSET/icon_256x256.png"
cp "$ICON_SRC/icon_512.png"  "$ICONSET/icon_256x256@2x.png"
cp "$ICON_SRC/icon_512.png"  "$ICONSET/icon_512x512.png"
cp "$ICON_SRC/icon_1024.png" "$ICONSET/icon_512x512@2x.png"
iconutil -c icns "$ICONSET" -o "$BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>tr</string></array>
  <key>CFBundleExecutable</key><string>Kovan</string>
  <key>CFBundleIdentifier</key><string>app.kovan</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundleName</key><string>Kovan</string>
  <key>CFBundleDisplayName</key><string>Kovan</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>SUEnableSystemProfiling</key><false/>
PLIST
# The update feed and key (ADR-0020): without both the app has no updater.
FEED="${KOVAN_APPCAST_URL:-$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("feedURL",""))' "$ROOT/scripts/update-feed.json")}"
EDKEY="${KOVAN_SPARKLE_PUBLIC_KEY:-$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("publicEDKey",""))' "$ROOT/scripts/update-feed.json")}"
if [ -n "$FEED" ] && [ -n "$EDKEY" ]; then
  cat >>"$BUNDLE/Contents/Info.plist" <<PLIST
  <key>SUFeedURL</key><string>$FEED</string>
  <key>SUPublicEDKey</key><string>$EDKEY</string>
PLIST
fi
cat >>"$BUNDLE/Contents/Info.plist" <<PLIST
</dict>
</plist>
PLIST
plutil -lint "$BUNDLE/Contents/Info.plist" >/dev/null

# Licences of the third-party code and fonts inside the app (ADR-0017): SwiftPM checkouts and font folder.
ACK="$BUNDLE/Contents/Resources/Acknowledgements.txt"
{
  echo "Kovan $VERSION ($BUILD_NUMBER) — third-party software"
  echo
  echo "Kovan is licensed under the Apache License 2.0. It includes the following components."
  for component in "SwiftTerm:.build/checkouts/SwiftTerm/LICENSE" "GRDB.swift:.build/checkouts/GRDB.swift/LICENSE" \
    "Inter (font):Packages/KovanUI/Sources/KovanUI/Resources/Fonts/Inter-LICENSE.txt" \
    "JetBrains Mono (font):Packages/KovanUI/Sources/KovanUI/Resources/Fonts/JetBrainsMono-OFL.txt" \
    "Sparkle:.build/artifacts/sparkle/Sparkle/LICENSE" \
    "Monaco Editor:Packages/KovanUI/Sources/KovanUI/EditorWeb/monaco/LICENSE" \
    "Monaco Editor third-party notices:Packages/KovanUI/Sources/KovanUI/EditorWeb/monaco/ThirdPartyNotices.txt" \
    "markdown-it:Packages/KovanUI/Sources/KovanUI/EditorWeb/vendor/markdown-it-LICENSE" \
    "DOMPurify:Packages/KovanUI/Sources/KovanUI/EditorWeb/vendor/dompurify-LICENSE"; do
    name="${component%%:*}"
    file="$ROOT/${component#*:}"
    [ -f "$file" ] || { echo "make-app: licence missing for $name: $file" >&2; exit 1; }
    printf '\n\n==== %s ====\n\n' "$name"
    cat "$file"
  done
} >"$ACK"

echo "==> Signing (ad hoc)"
codesign --force --sign - --options runtime "$BUNDLE/Contents/Frameworks/Sparkle.framework"
codesign --force --sign - --options runtime "$BUNDLE/Contents/Helpers/kovan-hook"
codesign --force --sign - --options runtime "$BUNDLE/Contents/Helpers/bin/kovan"
codesign --force --sign - --options runtime "$BUNDLE/Contents/XPCServices/KovanSimulatorBridge.xpc"
# Ad hoc: the embedded ad hoc Sparkle needs library validation relaxed (scripts/adhoc.entitlements).
codesign --force --sign - --options runtime --entitlements "$ROOT/scripts/adhoc.entitlements" "$BUNDLE"

mkdir -p "$OUTPUT"
if [ -d "$APP" ]; then
  # Replace the previous bundle; only ever this one path inside the output directory.
  mv "$APP" "$STAGING/previous.app"
fi
mv "$BUNDLE" "$APP"
echo "==> Done: $APP"
echo "    Open it with:  open \"$APP\""
