#!/bin/bash
# The Homebrew cask (F2-OPS-06). Runbook: kovan-vault/runbooks/release-signing.md, step 6.
#
#   scripts/cask.sh DMG [--tap DIR]
#       writes the version and SHA-256 of a released Kovan-<version>.dmg into
#       packaging/homebrew/kovan.rb; the checksum must match the .sha256 file beside the DMG when there
#       is one. With --tap, the cask is then copied to DIR/Casks/kovan.rb (a checkout of
#       ulascanerturk/homebrew-kovan). Nothing is committed or pushed here.
#
# The cask follows the stable channel only: a pre-release (a version with a "-" part) is refused.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CASK="$ROOT/packaging/homebrew/kovan.rb"

DMG=""
TAP=""
while [ $# -gt 0 ]; do
  case "$1" in
    --tap) TAP="${2:?cask: --tap needs a directory}"; shift ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    -*) echo "cask: unknown option $1" >&2; exit 2 ;;
    *) DMG="$1" ;;
  esac
  shift
done
[ -n "$DMG" ] || { echo "cask: give the released DMG" >&2; exit 2; }
[ -f "$DMG" ] || { echo "cask: no such file: $DMG" >&2; exit 1; }

name="$(basename "$DMG")"
if [[ ! "$name" =~ ^Kovan-([0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?)\.dmg$ ]]; then
  echo "cask: expected a file named Kovan-<version>.dmg, got $name" >&2
  exit 1
fi
version="${BASH_REMATCH[1]}"
if [[ "$version" == *-* ]]; then
  echo "cask: $version is a pre-release; the cask follows the stable channel only" >&2
  exit 1
fi

sha="$(shasum -a 256 "$DMG" | cut -d ' ' -f 1)"
if [ -f "$DMG.sha256" ]; then
  expected="$(cut -d ' ' -f 1 "$DMG.sha256")"
  [ "$sha" = "$expected" ] || { echo "cask: $name does not match $name.sha256" >&2; exit 1; }
fi

work="$(mktemp "${TMPDIR:-/tmp}/kovan-cask.XXXXXX")"
trap 'rm -f "$work"' EXIT
sed -E \
  -e "s/^(  version )\"[^\"]*\"$/\\1\"$version\"/" \
  -e "s/^(  sha256 )\"[^\"]*\"$/\\1\"$sha\"/" \
  "$CASK" > "$work"
if ! grep -qx "  version \"$version\"" "$work" || ! grep -qx "  sha256 \"$sha\"" "$work"; then
  echo "cask: could not find the version and sha256 lines in $CASK" >&2
  exit 1
fi
ruby -c "$work" >/dev/null
cp "$work" "$CASK"
echo "cask: $CASK → $version ($sha)"

if [ -n "$TAP" ]; then
  mkdir -p "$TAP/Casks"
  cp "$CASK" "$TAP/Casks/kovan.rb"
  echo "cask: copied to $TAP/Casks/kovan.rb"
fi
