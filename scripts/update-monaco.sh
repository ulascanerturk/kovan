#!/bin/bash
# Vendors the Monaco editor into KovanUI (ADR-0021). The build never downloads it; only this script does.
#
#   scripts/update-monaco.sh
#
# Fetches the pinned npm tarball, checks its SHA-512 integrity, and replaces
# Packages/KovanUI/Sources/KovanUI/EditorWeb/monaco/ with the minified AMD build (min/vs) without the
# UI translations (nls/lang), plus LICENSE and ThirdPartyNotices.txt. To upgrade, change VERSION and
# INTEGRITY (`npm view monaco-editor@<version> dist.integrity`) and the version in ADR-0021.
set -euo pipefail

VERSION="0.58.0"
INTEGRITY="sha512-Lj5hlfT4zdM5GSG9VxTHslWnwibGBvO6d9Mq/+9zmb1CkTZnib4+uAZUKl1zg+tMHRgY2OGax6hHKZNBtldR1g=="
URL="https://registry.npmjs.org/monaco-editor/-/monaco-editor-$VERSION.tgz"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="$ROOT/Packages/KovanUI/Sources/KovanUI/EditorWeb/monaco"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> Downloading monaco-editor $VERSION"
curl --fail --silent --show-error --location --output "$WORK/monaco.tgz" "$URL"

actual="sha512-$(openssl dgst -sha512 -binary "$WORK/monaco.tgz" | openssl base64 -A)"
if [ "$actual" != "$INTEGRITY" ]; then
  echo "update-monaco: integrity mismatch" >&2
  echo "  expected $INTEGRITY" >&2
  echo "  actual   $actual" >&2
  exit 1
fi

mkdir -p "$WORK/extract"
tar -xzf "$WORK/monaco.tgz" -C "$WORK/extract"
PACKAGE="$WORK/extract/package"
[ -d "$PACKAGE/min/vs" ] || { echo "update-monaco: min/vs missing in the tarball" >&2; exit 1; }

echo "==> Replacing $TARGET"
STAGE="$WORK/stage"
mkdir -p "$STAGE"
cp -R "$PACKAGE/min/vs" "$STAGE/vs"
rm -rf "$STAGE/vs/nls/lang"
cp "$PACKAGE/LICENSE" "$PACKAGE/ThirdPartyNotices.txt" "$STAGE/"
printf '%s\n' "$VERSION" >"$STAGE/VERSION"
# Only this one directory is ever replaced.
case "$TARGET" in
  */Packages/KovanUI/Sources/KovanUI/EditorWeb/monaco) ;;
  *) echo "update-monaco: unexpected target $TARGET" >&2; exit 1 ;;
esac
mkdir -p "$(dirname "$TARGET")"
if [ -d "$TARGET" ]; then mv "$TARGET" "$WORK/previous"; fi
mv "$STAGE" "$TARGET"
du -sh "$TARGET"
