#!/bin/bash
# Checks scripts/export-public.py and scripts/audit-history.py on a throwaway repository with seeded
# problems: a private directory and a private glob, a commit that only touches private files, a foreign
# identity, an attribution trailer, a real-looking key and a personal address. Never touches this
# repository.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/kovan-export-test.XXXXXX")"
trap 'rm -r "$WORK"' EXIT
fail() {
  echo "FAIL: $1" >&2
  exit 1
}
export_to() { # export_to <out> <config>
  python3 -I "$ROOT/scripts/export-public.py" --repo "$WORK/src" --config "$2" --out "$1" >/dev/null
}

git init --quiet --initial-branch main "$WORK/src"
cd "$WORK/src"
git config user.name "Someone Else"
git config user.email "someone@example.com"
mkdir -p tools/private app/vendor
echo "print('hi')" >app/main.py
echo "loader" >app/vendor/loader.js
echo "secret notes" >tools/private/notes.md
git add . && git commit --quiet -m "first" -m "Co-Authored-By: Helper <noreply@helper.invalid>"
FIRST_SOURCE="$(git rev-parse HEAD)"
echo "more" >>tools/private/notes.md
git add . && git commit --quiet -m "only private"
echo "key = \"AIza$(printf 'Q%.0s' {1..35})\"" >app/config.py
echo "mail = \"jane.doe@company.test\"" >>app/config.py
git add . && git commit --quiet -m "config" -m "Refs: X-2" -m "Co-Authored-By: Helper <noreply@helper.invalid>"

settings() { # settings <publicStart>
  cat <<EOF
{
  "branch": "main",
  "publicStart": "$1",
  "identity": { "name": "Public Person", "email": "public@example.com" },
  "signoff": true,
  "exclude": ["tools/private/", "app/*/loader.js"],
  "dropMessageLines": ["(?i)^\\\\s*co-authored-by:"],
  "forbiddenInMessages": ["(?i)co-authored-by"]
}
EOF
}
settings "$FIRST_SOURCE" >"$WORK/config.json"
settings "" >"$WORK/first-publication.json"
settings "0000000000000000000000000000000000000000" >"$WORK/bad-start.json"
: >"$WORK/allow"

# 1. Recorded start: one initial commit, then the later public commits one by one.
export_to "$WORK/public.git" "$WORK/config.json"
PUB=(git --git-dir "$WORK/public.git")
[ "$("${PUB[@]}" rev-list --count main)" = 2 ] || fail "expected the initial commit and one later commit"
ROOT_COMMIT="$("${PUB[@]}" rev-list --max-parents=0 main)"
grep -q '^Initial public release of Kovan$' <<<"$("${PUB[@]}" log -1 --format=%B "$ROOT_COMMIT")" ||
  fail "the first public commit is not the initial release"
grep -q '^tools/' <<<"$("${PUB[@]}" ls-tree -r --name-only main)" && fail "a private directory was exported"
grep -q 'loader.js' <<<"$("${PUB[@]}" ls-tree -r --name-only main)" && fail "a private glob was exported"
[ "$("${PUB[@]}" log --format='%an <%ae>|%cn <%ce>' main | sort -u)" = "Public Person <public@example.com>|Public Person <public@example.com>" ] ||
  fail "identity not rewritten"
grep -qi 'co-authored-by' <<<"$("${PUB[@]}" log --format=%B main)" && fail "attribution line kept"
[ "$(grep -c '^Signed-off-by: Public Person <public@example.com>$' <<<"$("${PUB[@]}" log --format=%B main)")" = 2 ] ||
  fail "sign-off missing"
LAST_MESSAGE="$("${PUB[@]}" log -1 --format=%B main)"
grep -q '^Refs: X-2$' <<<"${LAST_MESSAGE%%Signed-off-by*}" || fail "trailer block lost"
[ "$("${PUB[@]}" show main:app/main.py)" = "print('hi')" ] || fail "content changed"

FIRST="$("${PUB[@]}" rev-parse main)"
export_to "$WORK/again.git" "$WORK/config.json"
[ "$(git --git-dir "$WORK/again.git" rev-parse main)" = "$FIRST" ] || fail "export is not deterministic"

# 2. No start recorded yet: the whole branch is the initial commit, with the tip's tree.
export_to "$WORK/first.git" "$WORK/first-publication.json"
[ "$(git --git-dir "$WORK/first.git" rev-list --count main)" = 1 ] || fail "first publication is not one commit"
[ "$(git --git-dir "$WORK/first.git" rev-parse 'main^{tree}')" = "$("${PUB[@]}" rev-parse 'main^{tree}')" ] ||
  fail "the initial commit does not carry the tip's public tree"

# 3. A start that is not on the branch (the history was rewritten) is refused.
python3 -I "$ROOT/scripts/export-public.py" --repo "$WORK/src" --config "$WORK/bad-start.json" \
  --out "$WORK/bad.git" >/dev/null 2>&1 && fail "an unknown publicStart was accepted"

# 4. The audit finds the seeded key and address in both, and the private paths, identity and messages
#    only in the source.
out="$(python3 -I "$ROOT/scripts/audit-history.py" --repo "$WORK/src" --public "$WORK/config.json" --allow "$WORK/allow" || true)"
for expected in "google-key" "personal email" "private path in history  tools/private/notes.md" \
  "private path in history  app/vendor/loader.js" "identity" "signoff" "forbidden"; do
  grep -q "$expected" <<<"$out" || fail "audit missed: $expected"
done
grep -q "jane.doe" <<<"$out" && fail "audit printed an address unmasked"
grep -q "QQQQQQQQ" <<<"$out" && fail "audit printed a key unmasked"
out="$(python3 -I "$ROOT/scripts/audit-history.py" --repo "$WORK/public.git" --public "$WORK/config.json" --allow "$WORK/allow" || true)"
grep -q "google-key" <<<"$out" || fail "audit missed the key in the export"
grep -qE "private path|identity|signoff|forbidden" <<<"$out" && fail "export still has private paths, identity or message problems"
echo "public export check: ok"
