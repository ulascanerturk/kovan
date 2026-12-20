#!/bin/bash
# Records the hook payloads of a real agent CLI and turns them into scrubbed contract fixtures.
#
#   scripts/record-hook-fixtures.sh claude|codex <profile directory> [--out <directory>] [--no-resume]
#
# The profile directory is a CLI configuration directory in which Kovan's hooks are already installed and
# trusted (for example a Kovan account profile's `~/.kovan/profiles/<slug>/claude`, or `~/.claude` for the default
# Claude account). Nothing in it is changed: the CLI runs with KOVAN_HOOK pointing at
# scripts/hook-recorder.sh, so the entries Kovan installed hand their payloads to the recorder instead of
# `kovan-hook`. The session uses the account and its quota, and the CLI writes its usual transcript into the
# profile — run it only on purpose (runbook: record-hook-fixtures, maintainer docs).
#
# The CLI starts in a throwaway git project under a private temporary directory, and the raw payloads stay
# there. After the CLI exits it can be started a second time to resume the conversation (a model can be
# given then); after that scripts/scrub-hook-fixtures.py writes the fixtures to
# Packages/KovanAgents/Tests/KovanAgentsTests/Fixtures/hooks/<agent>/<version>/ (or --out).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RECORDER="$ROOT/scripts/hook-recorder.sh"
FIXTURES="$ROOT/Packages/KovanAgents/Tests/KovanAgentsTests/Fixtures/hooks"

usage() {
  echo "usage: $0 claude|codex <profile directory> [--out <directory>] [--no-resume]" >&2
  exit 2
}

[ $# -ge 2 ] || usage
AGENT="$1"
PROFILE="${2%/}"
shift 2
OUT=""
RESUME=1
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="${2:?--out needs a directory}"; shift 2 ;;
    --no-resume) RESUME=0; shift ;;
    *) usage ;;
  esac
done

case "$AGENT" in
  claude)
    CLI=claude FOLDER=claude-code CONFIG="$PROFILE/settings.json"
    ;;
  codex)
    CLI=codex FOLDER=codex CONFIG="$PROFILE/hooks.json"
    ;;
  *) usage ;;
esac

command -v "$CLI" >/dev/null || { echo "error: '$CLI' is not on PATH" >&2; exit 1; }
[ -d "$PROFILE" ] || { echo "error: no such profile directory: $PROFILE" >&2; exit 1; }
if ! grep -q 'KOVAN_HOOK' "$CONFIG" 2>/dev/null; then
  echo "error: Kovan's hooks are not installed in $CONFIG — install them from Kovan's account screen first" >&2
  exit 1
fi

VERSION="$("$CLI" --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
[ -n "$VERSION" ] || { echo "error: could not read the version of '$CLI'" >&2; exit 1; }
OUT="${OUT:-$FIXTURES/$FOLDER/$VERSION}"
if [ -e "$OUT" ]; then
  echo "error: $OUT already exists — move it away or give --out" >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/kovan-record.XXXXXX")"
chmod 700 "$WORK"
RAW="$WORK/raw"
PROJECT="$WORK/project"
mkdir -p "$RAW" "$PROJECT"

# A small project the agent can read, change and test.
(
  cd "$PROJECT"
  git init -q
  cat >hesap.py <<'EOF'
def topla(a, b):
    return a + b


def bol(a, b):
    return a / b
EOF
  printf '# Kayıt projesi\n\nKovan hook fikstürleri için geçici proje.\n' >README.md
  git add . && git -c user.name=kovan -c user.email=kovan@example.com commit -qm "ilk"
)

run_cli() { # run_cli <arguments…>
  local -a profile_env
  if [ "$AGENT" = claude ]; then
    # The default account keeps its state in ~/.claude.json and must not get CLAUDE_CONFIG_DIR.
    if [ "$PROFILE" = "$HOME/.claude" ]; then profile_env=(-u CLAUDE_CONFIG_DIR); else profile_env=(CLAUDE_CONFIG_DIR="$PROFILE"); fi
  else
    profile_env=(CODEX_HOME="$PROFILE")
    # Codex hands its work to a shared background server that keeps the environment of whatever session
    # started it, so the hooks would run with that session's KOVAN_HOOK and nothing would be recorded.
    # Without the server the hooks run in this process, with the environment given here.
    set -- "$@" --no-daemon
  fi
  (
    cd "$PROJECT"
    env -u KOVAN_SOCKET -u KOVAN_SESSION_ID "${profile_env[@]}" \
      KOVAN_HOOK="$RECORDER" KOVAN_RECORD_DIR="$RAW" "$CLI" "$@"
  ) || true
}

cat <<EOF

Kayıt: $CLI $VERSION · profil $PROFILE
Proje: $PROJECT (geçici)

Bu oturumda sırasıyla:
  1. Bir istem gönderin: "hesap.py için testleri yaz ve çalıştır"
  2. Dosya yazma / komut onayı istendiğinde bir kez izin verin, bir kez reddedin.
     Hook karar yazmıyor: CLI'ın kendi onay istemini gösterip göstermediğini not edin (Q1).
  3. Ajan bitince bir süre bekleyin (boşta bildirimi).
  4. Oturum içinde modeli değiştirin: /model (Q2) ve bir istem daha gönderin.
  5. Çıkın (/exit ya da Ctrl-D iki kez).
Status line'da "● Kovan hook kaydı" görünüyorsa kayıt açıktır (yalnızca Claude Code).

EOF
run_cli

if [ "$RESUME" = 1 ]; then
  printf '\nSohbet devam ettirilerek yeniden başlatılsın mı? (Q2: model verilebilir) [e/H] '
  read -r answer
  case "$answer" in
    e | E | y | Y)
      printf 'Model (boş bırakılabilir): '
      read -r model
      if [ "$AGENT" = claude ]; then args=(--continue); else args=(resume --last); fi
      [ -n "$model" ] && args+=(--model "$model")
      echo "Bir istem gönderin, modeli doğrulayın, sonra çıkın."
      run_cli "${args[@]}"
      ;;
  esac
fi

echo
python3 "$ROOT/scripts/scrub-hook-fixtures.py" --agent "$FOLDER" --version "$VERSION" \
  --raw "$RAW" --out "$OUT" --home "$HOME" --project "$PROJECT"
echo
echo "Ham kayıtlar arındırılmamış metin içerir: inceledikten sonra silin → rm -r '$WORK'"
