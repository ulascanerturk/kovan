#!/bin/bash
# Vendors the editor tab's web code into KovanUI (ADR-0021): the Monaco editor and the Markdown preview's
# libraries. The build never downloads them; only this script does.
#
#   scripts/update-monaco.sh
#
# Fetches each pinned npm tarball and checks its SHA-512 integrity, then replaces
#   Packages/KovanUI/Sources/KovanUI/EditorWeb/monaco/  the minified AMD build (min/vs) without the UI
#                                                       translations (nls/lang), LICENSE, ThirdPartyNotices.txt
#   Packages/KovanUI/Sources/KovanUI/EditorWeb/vendor/  markdown-it and DOMPurify (UMD builds) with licences
# To upgrade, change the version and integrity (`npm view <package>@<version> dist.integrity`) here and in
# ADR-0021.
set -euo pipefail

VERSION="0.58.0"
INTEGRITY="sha512-Lj5hlfT4zdM5GSG9VxTHslWnwibGBvO6d9Mq/+9zmb1CkTZnib4+uAZUKl1zg+tMHRgY2OGax6hHKZNBtldR1g=="
MARKDOWN_IT_VERSION="15.0.3"
MARKDOWN_IT_INTEGRITY="sha512-+Az7Ojz3iRGu8KYMvJ6xVhvrxP3eE+vEtJX75Ow88XBpcQNV/0lGX5ZynIIBftREo4DC2jsveAMDaeltmm8QvQ=="
DOMPURIFY_VERSION="3.5.1"
DOMPURIFY_INTEGRITY="sha512-9fRTM0QJhaSDzR2y4Ym59AW3J3wvNIsQrFQmDilCsExEA/Daks2t5UXh75tE38PB7v8S2/3+JP1UT89Zo9YvEg=="

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EDITOR_WEB="$ROOT/Packages/KovanUI/Sources/KovanUI/EditorWeb"
TARGET="$EDITOR_WEB/monaco"
VENDOR="$EDITOR_WEB/vendor"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# fetch <package> <version> <integrity>: downloads, verifies and unpacks to $WORK/<package>/package.
fetch() {
  local name="$1" version="$2" integrity="$3"
  echo "==> Downloading $name $version"
  curl --fail --silent --show-error --location --output "$WORK/$name.tgz" \
    "https://registry.npmjs.org/$name/-/$name-$version.tgz"
  local actual
  actual="sha512-$(openssl dgst -sha512 -binary "$WORK/$name.tgz" | openssl base64 -A)"
  if [ "$actual" != "$integrity" ]; then
    echo "update-monaco: integrity mismatch for $name" >&2
    echo "  expected $integrity" >&2
    echo "  actual   $actual" >&2
    exit 1
  fi
  mkdir -p "$WORK/$name"
  tar -xzf "$WORK/$name.tgz" -C "$WORK/$name"
}

fetch monaco-editor "$VERSION" "$INTEGRITY"
fetch markdown-it "$MARKDOWN_IT_VERSION" "$MARKDOWN_IT_INTEGRITY"
fetch dompurify "$DOMPURIFY_VERSION" "$DOMPURIFY_INTEGRITY"
PACKAGE="$WORK/monaco-editor/package"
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

echo "==> Replacing $VENDOR"
VENDOR_STAGE="$WORK/vendor"
mkdir -p "$VENDOR_STAGE"
cp "$WORK/markdown-it/package/dist/browser/markdown-it.umd.min.js" "$VENDOR_STAGE/markdown-it.min.js"
cp "$WORK/markdown-it/package/LICENSE" "$VENDOR_STAGE/markdown-it-LICENSE"
cp "$WORK/dompurify/package/dist/purify.min.js" "$VENDOR_STAGE/purify.min.js"
cp "$WORK/dompurify/package/LICENSE" "$VENDOR_STAGE/dompurify-LICENSE"
printf 'markdown-it %s\ndompurify %s\n' "$MARKDOWN_IT_VERSION" "$DOMPURIFY_VERSION" >"$VENDOR_STAGE/VERSIONS"
case "$VENDOR" in
  */Packages/KovanUI/Sources/KovanUI/EditorWeb/vendor) ;;
  *) echo "update-monaco: unexpected target $VENDOR" >&2; exit 1 ;;
esac
if [ -d "$VENDOR" ]; then mv "$VENDOR" "$WORK/previous-vendor"; fi
mv "$VENDOR_STAGE" "$VENDOR"
du -sh "$VENDOR"
