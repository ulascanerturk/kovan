#!/bin/bash
# Sparkle's release tools and the appcast (ADR-0020). Runbook: kovan-vault/runbooks/release-signing.md.
#
#   scripts/appcast.sh --fetch-tools
#       downloads the pinned Sparkle tools (checksum verified) and prints their bin directory —
#       generate_keys there makes the EdDSA key pair (the private half goes into the login Keychain)
#   scripts/appcast.sh --archives DIR --url-prefix URL [--channel beta] [--ed-key-file FILE] [--output FILE]
#       writes the appcast for the DMGs in DIR (default output: build/appcast/appcast.xml); an existing
#       appcast at the output is read first, so older entries stay. The private key comes from the
#       Keychain, or from FILE (CI). Nothing is published here.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="2.10.1"   # keep equal to the Sparkle version in Package.swift
SHA256="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
TOOLS="$ROOT/build/sparkle-tools/$VERSION"

fetch_tools() {
  [ -x "$TOOLS/bin/generate_appcast" ] && return 0
  local work
  work="$(mktemp -d "${TMPDIR:-/tmp}/kovan-sparkle.XXXXXX")"
  curl -fsSL -o "$work/sparkle.tar.xz" \
    "https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz"
  echo "$SHA256  $work/sparkle.tar.xz" | shasum -a 256 -c --quiet ||
    { echo "appcast: checksum mismatch for Sparkle $VERSION tools" >&2; rm -r "$work"; exit 1; }
  mkdir -p "$TOOLS"
  tar -xJf "$work/sparkle.tar.xz" -C "$TOOLS" bin
  rm -r "$work"
}

ARCHIVES=""
PREFIX=""
CHANNEL=""
KEY_FILE=""
OUT="$ROOT/build/appcast/appcast.xml"
while [ $# -gt 0 ]; do
  case "$1" in
    --fetch-tools) fetch_tools; echo "$TOOLS/bin"; exit 0 ;;
    --archives) ARCHIVES="$2"; shift ;;
    --url-prefix) PREFIX="$2"; shift ;;
    --channel) CHANNEL="$2"; shift ;;
    --ed-key-file) KEY_FILE="$2"; shift ;;
    --output) OUT="$2"; shift ;;
    *) sed -n '3,12p' "$0" >&2; exit 2 ;;
  esac
  shift
done
[ -n "$ARCHIVES" ] && [ -n "$PREFIX" ] || { sed -n '3,12p' "$0" >&2; exit 2; }
case "$PREFIX" in https://*) ;; *) echo "appcast: --url-prefix must be https" >&2; exit 2 ;; esac

fetch_tools
WORK="$(mktemp -d "${TMPDIR:-/tmp}/kovan-appcast.XXXXXX")"
trap 'rm -r "$WORK"' EXIT
# generate_appcast works in one directory: the archives, plus the previous appcast to keep its entries.
cp "$ARCHIVES"/*.dmg "$WORK/"
[ -f "$OUT" ] && cp "$OUT" "$WORK/appcast.xml"
args=(--download-url-prefix "${PREFIX%/}/")
[ -n "$CHANNEL" ] && args+=(--channel "$CHANNEL")
[ -n "$KEY_FILE" ] && args+=(--ed-key-file "$KEY_FILE")
"$TOOLS/bin/generate_appcast" "${args[@]}" "$WORK"
# generate_appcast signs nothing, silently, when the app in a DMG carries no SUPublicEDKey; Sparkle
# would then refuse every update. Every enclosure must have its EdDSA signature.
enclosures="$(grep -c '<enclosure ' "$WORK/appcast.xml" || true)"
signed="$(grep -c 'sparkle:edSignature=' "$WORK/appcast.xml" || true)"
if [ "$enclosures" = 0 ] || [ "$signed" != "$enclosures" ]; then
  echo "appcast: $signed of $enclosures updates are signed — is the app built with the update key (scripts/update-feed.json)?" >&2
  exit 1
fi
mkdir -p "$(dirname "$OUT")"
cp "$WORK/appcast.xml" "$OUT"
echo "appcast: $OUT"
