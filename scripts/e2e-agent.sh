#!/bin/bash
# End-to-end check of the agent path without a real agent CLI:
#
#   kovan-hook → EventBridge → adapter → SessionStore → SQLite
#
# A stand-in `claude` script calls the hook commands the way the CLI would. Nine scenarios run:
#   1. an agent tab opened with an account profile (KOVAN_AUTOSTART_AGENT);
#   2. an agent started by hand inside a plain shell tab (the hooks are called from .zshrc);
#   3. three groups of three agent tabs with two accounts: every session reports, and each account's
#      sessions used only that account's configuration directory.
#   4. an approval request whose hook waits for a decision: Kovan answers it (KOVAN_AUTODECIDE stands in
#      for the click on the card) and the hook prints the decision for the CLI.
#   5. an agent tab with a Codex profile: hooks.json in its own CODEX_HOME, events through `kovan-hook codex`.
#   6. an existing Claude account (`~/.claude-<name>` in the temporary home) linked by its short code: the
#      session runs for that account without inheriting API keys or endpoints, and the account's own
#      hooks and status line survive the installation.
#   7. the side assistant: two messages run the account's CLI in print mode — read-only tools, the message on
#      standard input, a conversation of its own that the second message resumes, no link to the hooks.
#   8. recording hook fixtures: scripts/hook-recorder.sh in place of kovan-hook records what a stand-in CLI
#      sends, scripts/scrub-hook-fixtures.py leaves no home path, login name, e-mail address or prompt in
#      the fixtures, and the profile's configuration is not changed.
#   9. the agent drives the browser through the real `kovan` CLI and socket (ADR-0039): it fills a form and gets
#      the page back in one step, a `confirm` does not hold it up, a new tab becomes its own, and it reads the
#      console and takes a picture.
#
# Everything lives in a temporary directory: the user's home, CLI configuration, Keychain and
# Kovan data are never touched. ZDOTDIR is cleared so the shells read the temporary home.
#
#   scripts/e2e-agent.sh [directory to keep the results in]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${1:-$(mktemp -d "${TMPDIR:-/tmp}/kovan-e2e.XXXXXX")}"
mkdir -p "$WORK"

echo "==> Building"
swift build --package-path "$ROOT" --product Kovan >/dev/null
swift build -c release --package-path "$ROOT/Tools/kovan-hook" >/dev/null
APP="$(swift build --package-path "$ROOT" --show-bin-path)/Kovan"
HOOK="$(swift build -c release --package-path "$ROOT/Tools/kovan-hook" --show-bin-path)/kovan-hook"

failures=0
expect() { # expect <label> <actual> <wanted>
  if [ "$2" = "$3" ]; then
    echo "  ok   $1: $2"
  else
    echo "  FAIL $1: got '$2', wanted '$3'"
    failures=$((failures + 1))
  fi
}

# Runs the app until it has written its snapshot and quit; kills it if it hangs.
run_app() { # run_app <scenario directory> [NAME=value ...]
  local dir="$1"
  shift
  (
    cd "$dir"
    env -u ZDOTDIR HOME="$dir/home" KOVAN_DATA_DIR="$dir/data" KOVAN_HOOK_PATH="$HOOK" \
      KOVAN_SNAPSHOT="$dir/window.png" "$@" "$APP" -AppleLanguages '(tr)' >"$dir/app.log" 2>&1 &
    local pid=$!
    for _ in $(seq 1 100); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.25
    done
    if kill -0 "$pid" 2>/dev/null; then
      echo "  FAIL the app did not quit by itself; stopping it" >&2
      kill "$pid"
      exit 1
    fi
  ) || failures=$((failures + 1))
}

query() { sqlite3 "$1/data/kovan.sqlite" "$2"; }

# --- 1. Agent tab opened with an account profile -------------------------------------------------
echo "==> Scenario 1: agent tab with an account profile"
ONE="$WORK/profile"
mkdir -p "$ONE/home" "$ONE/bin" "$ONE/data"
cat >"$ONE/bin/claude" <<'EOF'
#!/bin/sh
# Stand-in for the Claude Code CLI: calls the installed hook commands the way the CLI would.
hook() { printf '%s' "$2" | "$KOVAN_HOOK" claude "$1"; }
echo "stand-in claude: CLAUDE_CONFIG_DIR=$CLAUDE_CONFIG_DIR"
hook SessionStart '{"session_id":"e2e-1","source":"startup","model":"claude-opus-5-5"}'
sleep 0.2
hook UserPromptSubmit '{"prompt":"checkout akışı için testleri yaz"}'
hook PreToolUse '{"tool_name":"Bash","tool_input":{"command":"npm test -- checkout"}}'
hook StatusLine '{"model":{"id":"claude-opus-5-5","display_name":"Opus"},"context_window":{"total_input_tokens":124000,"context_window_size":200000,"used_percentage":62},"rate_limits":{"five_hour":{"used_percentage":58}}}'
echo "working"
sleep 30
EOF
chmod +x "$ONE/bin/claude"
run_app "$ONE" PATH="$ONE/bin:/usr/bin:/bin:/usr/sbin:/sbin" KOVAN_AUTOSTART_AGENT=Test

SETTINGS="$ONE/data/profiles/test/claude/settings.json"
expect "profile directory is under the data directory" "$([ -f "$SETTINGS" ] && echo yes || echo no)" "yes"
expect "hooks installed" "$(grep -c '"PermissionRequest"' "$SETTINGS" 2>/dev/null || true)" "1"
expect "account stored" "$(query "$ONE" "select display_name || '|' || badge_letter || '|' || agent from account_profile;")" "Test|T|claude-code"
expect "session agent" "$(query "$ONE" "select agent from session;")" "claude-code"
expect "session linked to the account" "$(query "$ONE" "select count(*) from session s join account_profile a on a.id = s.account_id;")" "1"
expect "model from the hook, name from the catalog" "$(query "$ONE" "select model_id || '|' || model_display from session;")" "claude-opus-5-5|Claude Opus 5.5"
expect "agent session id" "$(query "$ONE" "select agent_session_id from session;")" "e2e-1"
expect "purpose decided from the first prompt and tool" "$(query "$ONE" "select purpose from session;")" "test"
expect "context usage" "$(query "$ONE" "select ctx_used || '/' || ctx_window from session;")" "124000/200000"

# --- 2. Agent started by hand in a plain shell tab -----------------------------------------------
echo "==> Scenario 2: agent started by hand in a shell tab"
TWO="$WORK/by-hand"
mkdir -p "$TWO/home" "$TWO/data"
cat >"$TWO/home/.zshrc" <<'EOF'
PS1='%~ %# '
# Stand-in for a `claude` the user typed: its hooks report through the tab's own link.
if [ -x "${KOVAN_HOOK:-}" ]; then
  printf '%s' '{"session_id":"e2e-2","source":"startup","model":"claude-sonnet-5-5"}' | "$KOVAN_HOOK" claude SessionStart
  printf '%s' '{"prompt":"login hatasını ayıkla, stack trace ekte"}' | "$KOVAN_HOOK" claude UserPromptSubmit
fi
EOF
# The login shell of the user decides which startup files are read; this scenario needs zsh.
if [ "$(basename "$(dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null | awk '{print $2}')")" = "zsh" ]; then
  run_app "$TWO"
  expect "shell tab became an agent session" "$(query "$TWO" "select agent from session;")" "claude-code"
  expect "no account on a hand-started agent" "$(query "$TWO" "select account_id is null from session;")" "1"
  expect "model" "$(query "$TWO" "select model_id || '|' || model_display from session;")" "claude-sonnet-5-5|Claude Sonnet 5.5"
  expect "purpose" "$(query "$TWO" "select purpose from session;")" "debug"
else
  echo "  skip the login shell is not zsh"
fi

# --- 3. Three groups of three agent tabs with two accounts ----------------------------------------
echo "==> Scenario 3: 3 groups x 3 agent tabs, two accounts (no leak between accounts)"
THREE="$WORK/grid"
mkdir -p "$THREE/home" "$THREE/bin" "$THREE/data"
cat >"$THREE/bin/claude" <<'EOF'
#!/bin/sh
# Stand-in for the Claude Code CLI: leaves a trace in its own configuration directory, then reports.
echo "$KOVAN_SESSION_ID" >>"$CLAUDE_CONFIG_DIR/sessions-seen"
printf '{"session_id":"%s","source":"startup"}' "$KOVAN_SESSION_ID" | "$KOVAN_HOOK" claude SessionStart
sleep 30
EOF
chmod +x "$THREE/bin/claude"
run_app "$THREE" PATH="$THREE/bin:/usr/bin:/bin:/usr/sbin:/sbin" KOVAN_AUTOSTART_AGENT=Work,Personal KOVAN_AUTOSTART_GRID=3x3

expect "groups" "$(query "$THREE" "select count(*) from tab_group;")" "3"
expect "agent sessions" "$(query "$THREE" "select count(*) from session where agent = 'claude-code';")" "9"
expect "sessions per group" "$(query "$THREE" "select group_concat(n, ',') from (select count(*) n from session group by group_id);")" "3,3,3"
expect "every session heard from its agent" "$(query "$THREE" "select count(*) from session where upper(agent_session_id) = upper(id);")" "9"
for account in work personal; do
  seen="$(sort "$THREE/data/profiles/$account/claude/sessions-seen" 2>/dev/null | tr 'a-z' 'A-Z' | tr '\n' ' ')"
  stored="$(query "$THREE" "select upper(s.id) from session s join account_profile a on a.id = s.account_id where lower(a.display_name) = '$account' order by 1;" | tr '\n' ' ')"
  expect "sessions that used the '$account' configuration directory are that account's" "$seen" "$stored"
done
expect "accounts" "$(query "$THREE" "select group_concat(display_name || ':' || n, ',') from (select a.display_name, count(*) n from session s join account_profile a on a.id = s.account_id group by a.id order by a.sort_index);")" "Work:5,Personal:4"

# --- 4. An approval decided in Kovan reaches the hook ---------------------------------------------
echo "==> Scenario 4: an approval decided in Kovan reaches the waiting hook"
for verdict in allow deny; do
  FOUR="$WORK/decide-$verdict"
  mkdir -p "$FOUR/home" "$FOUR/bin" "$FOUR/data"
  cat >"$FOUR/bin/claude" <<'EOF'
#!/bin/sh
# Stand-in for the Claude Code CLI: asks for permission through the hook and keeps what it answers.
hook() { printf '%s' "$2" | "$KOVAN_HOOK" claude "$@"; }
printf '%s' '{"session_id":"e2e-4","source":"startup"}' | "$KOVAN_HOOK" claude SessionStart
printf '%s' '{"prompt":"veritabanını başlat"}' | "$KOVAN_HOOK" claude UserPromptSubmit
printf '%s' '{"tool_name":"Bash","tool_input":{"command":"docker compose up -d"}}' |
  "$KOVAN_HOOK" claude PermissionRequest --decision-timeout 5000 >"$CLAUDE_CONFIG_DIR/decision"
sleep 30
EOF
  chmod +x "$FOUR/bin/claude"
  run_app "$FOUR" PATH="$FOUR/bin:/usr/bin:/bin:/usr/sbin:/sbin" KOVAN_AUTOSTART_AGENT=Test KOVAN_AUTODECIDE="$verdict"
  answer="$(cat "$FOUR/data/profiles/test/claude/decision" 2>/dev/null || true)"
  expect "the hook printed the '$verdict' decision for the CLI" \
    "$(printf '%s' "$answer" | grep -c "\"behavior\":\"$verdict\"" || true)" "1"
  expect "the decision names the PermissionRequest hook" \
    "$(printf '%s' "$answer" | grep -c '"hookEventName":"PermissionRequest"' || true)" "1"
done

# --- 5. A Codex profile: its own CODEX_HOME, hooks.json and events ---------------------------------
echo "==> Scenario 5: an agent tab with a Codex profile"
FIVE="$WORK/codex"
mkdir -p "$FIVE/home" "$FIVE/bin" "$FIVE/data"
cat >"$FIVE/bin/codex" <<'EOF'
#!/bin/sh
# Stand-in for the Codex CLI: reports through the hooks installed in its own CODEX_HOME.
echo "$CODEX_HOME" >"$CODEX_HOME/home-seen"
echo "$*" >"$CODEX_HOME/args-seen"
printf '%s' '{"session_id":"e2e-5","hook_event_name":"SessionStart","source":"startup","cwd":"/tmp"}' |
  "$KOVAN_HOOK" codex SessionStart
printf '%s' '{"turn_id":"t1","prompt":"login hatasını ayıkla, stack trace ekte"}' | "$KOVAN_HOOK" codex UserPromptSubmit
sleep 30
EOF
chmod +x "$FIVE/bin/codex"
run_app "$FIVE" PATH="$FIVE/bin:/usr/bin:/bin:/usr/sbin:/sbin" KOVAN_AUTOSTART_AGENT=Team KOVAN_AUTOSTART_KIND=codex

CODEX_DIR="$FIVE/data/profiles/team/codex"
expect "hooks installed in the profile's hooks.json" "$(grep -c '"PermissionRequest"' "$CODEX_DIR/hooks.json" 2>/dev/null || true)" "1"
expect "the hook command is a no-op outside Kovan" "$(grep -c 'KOVAN_HOOK:-true' "$CODEX_DIR/hooks.json" 2>/dev/null | awk '{ print ($1 > 0) ? "yes" : "no" }')" "yes"
expect "the CLI ran with the profile directory as CODEX_HOME" "$(cat "$CODEX_DIR/home-seen" 2>/dev/null || true)" "$CODEX_DIR"
expect "the CLI was started without Codex's shared background server" "$(grep -c -- '--no-daemon' "$CODEX_DIR/args-seen" 2>/dev/null || true)" "1"
expect "account stored" "$(query "$FIVE" "select display_name || '|' || agent || '|' || provider from account_profile;")" "Team|codex|openai"
expect "session agent and conversation" "$(query "$FIVE" "select agent || '|' || agent_session_id from session;")" "codex|e2e-5"
expect "purpose decided from the prompt" "$(query "$FIVE" "select purpose from session;")" "debug"

# --- 6. An existing Claude account linked by its short code ---------------------------------------
echo "==> Scenario 6: an existing Claude account linked by its short code"
SIX="$WORK/linked"
ACCOUNT="$SIX/home/.claude-demo-work"
mkdir -p "$ACCOUNT" "$SIX/bin" "$SIX/data"
# The account as the CLI leaves it: who is signed in, and the user's own hook and status line.
printf '%s' '{"numStartups":7,"oauthAccount":{"emailAddress":"demo@example.com","organizationName":"Demo Org"}}' >"$ACCOUNT/.claude.json"
cat >"$ACCOUNT/settings.json" <<'EOF'
{
  "model": "opus",
  "hooks": { "Stop": [ { "hooks": [ { "type": "command", "command": "my-own-stop-hook" } ] } ] },
  "statusLine": { "type": "command", "command": "my-status" }
}
EOF
cp "$ACCOUNT/settings.json" "$SIX/settings.original"
# A startup file that exports an endpoint: the account's session must not inherit it.
echo 'export ANTHROPIC_BASE_URL="http://127.0.0.1:9/must-not-leak"' >"$SIX/home/.zshrc"
cat >"$SIX/bin/claude" <<'EOF'
#!/bin/sh
# Stand-in for the Claude Code CLI: records which account it was started for and what it inherited.
{
  echo "config=$CLAUDE_CONFIG_DIR"
  echo "key=${ANTHROPIC_API_KEY-unset}"
  echo "token=${CLAUDE_CODE_OAUTH_TOKEN-unset}"
  echo "base=${ANTHROPIC_BASE_URL-unset}"
} >"$CLAUDE_CONFIG_DIR/seen"
printf '%s' '{"session_id":"e2e-6","source":"startup"}' | "$KOVAN_HOOK" claude SessionStart
sleep 30
EOF
chmod +x "$SIX/bin/claude"
run_app "$SIX" PATH="$SIX/bin:/usr/bin:/bin:/usr/sbin:/sbin" ANTHROPIC_API_KEY=leaked-key \
  CLAUDE_CODE_OAUTH_TOKEN=leaked-token KOVAN_AUTOSTART_LINK=claude-demo-work

expect "account linked under a name from its short code, with who is signed in" \
  "$(query "$SIX" "select display_name || '|' || plan_label || '|' || agent from account_profile;")" "Demo Work|demo@example.com|claude-code"
expect "the profile uses the account's own directory" "$(query "$SIX" "select config_dir from account_profile;")" "$ACCOUNT"
expect "nothing was created in Kovan's profile directory" "$(ls "$SIX/data/profiles" 2>/dev/null | wc -l | tr -d ' ')" "0"
expect "the CLI ran for that account" "$(grep '^config=' "$ACCOUNT/seen" 2>/dev/null)" "config=$ACCOUNT"
expect "no API key was inherited" "$(grep '^key=' "$ACCOUNT/seen" 2>/dev/null)" "key=unset"
expect "no OAuth token was inherited" "$(grep '^token=' "$ACCOUNT/seen" 2>/dev/null)" "token=unset"
expect "the endpoint exported by the shell startup file was dropped" "$(grep '^base=' "$ACCOUNT/seen" 2>/dev/null)" "base=unset"
expect "the session reported through the account's hooks" "$(query "$SIX" "select agent || '|' || agent_session_id from session;")" "claude-code|e2e-6"
expect "the user's own hook is still there" "$(grep -c 'my-own-stop-hook' "$ACCOUNT/settings.json" 2>/dev/null || true)" "1"
expect "the user's status line is chained" "$(grep -c -- "--chain 'my-status'" "$ACCOUNT/settings.json" 2>/dev/null || true)" "1"
expect "the backup is the user's original file" "$(cmp -s "$SIX/settings.original" "$ACCOUNT/settings.json.kovan-backup" && echo same || echo different)" "same"

# --- 7. The side assistant: the account's CLI in print mode, a conversation of its own -------------
echo "==> Scenario 7: the side assistant runs the account's CLI without a terminal"
SEVEN="$WORK/assistant"
mkdir -p "$SEVEN/home" "$SEVEN/bin" "$SEVEN/data"
cat >"$SEVEN/bin/claude" <<'EOF'
#!/bin/sh
# Stand-in for the Claude Code CLI. In print mode it answers one message from standard input with a
# JSON result and records how it was called; asked for its models it lists one; otherwise it is the
# terminal's own session.
case " $* " in
  *" --input-format stream-json "*)
    # The question which models the account can use (ADR-0038): answered while the input is still open.
    read -r request
    {
      echo "args=$*"
      echo "stdin=$request"
      echo "link=${KOVAN_SESSION_ID-unset}"
    } >>"$CLAUDE_CONFIG_DIR/model-query"
    printf '%s\n' '{"type":"control_response","response":{"subtype":"success","request_id":"kovan-models","response":{"models":[{"value":"opus","resolvedModel":"claude-opus-5-6","displayName":"Opus"}]}}}'
    cat >/dev/null
    echo "ended" >>"$CLAUDE_CONFIG_DIR/model-query"
    exit 0
    ;;
  *" --print "*)
    turn=$(($(ls "$CLAUDE_CONFIG_DIR" | grep -c '^assistant-turn-') + 1))
    {
      echo "args=$*"
      echo "stdin=$(cat)"
      echo "link=${KOVAN_SESSION_ID-unset}"
      echo "cwd=$(pwd)"
    } >"$CLAUDE_CONFIG_DIR/assistant-turn-$turn"
    printf '{"type":"result","is_error":false,"result":"yanit %s","session_id":"side-%s"}' "$turn" "$turn"
    exit 0
    ;;
esac
echo "e2e-7 terminali hazır"
printf '%s' '{"session_id":"e2e-7","source":"startup"}' | "$KOVAN_HOOK" claude SessionStart
sleep 30
EOF
chmod +x "$SEVEN/bin/claude"
run_app "$SEVEN" PATH="$SEVEN/bin:/usr/bin:/bin:/usr/sbin:/sbin" KOVAN_AUTOSTART_AGENT=Test \
  KOVAN_ASSISTANT_PROMPT="ilk soru|ikinci soru" KOVAN_ASSISTANT_CONTEXT=0

TURNS="$SEVEN/data/profiles/test/claude"
expect "two messages, two runs of the CLI" "$(ls "$TURNS" 2>/dev/null | grep -c '^assistant-turn-')" "2"
expect "print mode, events as JSON Lines, read-only tools, no MCP servers" \
  "$(grep -c -- '--print --output-format stream-json --verbose --tools Read,Glob,Grep --strict-mcp-config' "$TURNS/assistant-turn-1" 2>/dev/null || true)" "1"
expect "the first message opens a conversation of its own" "$(grep -c -- '--session-id ' "$TURNS/assistant-turn-1" 2>/dev/null || true)" "1"
expect "the message travels on standard input" "$(grep '^stdin=' "$TURNS/assistant-turn-1" 2>/dev/null)" "stdin=ilk soru"
expect "the message is not on the command line" "$(grep '^args=' "$TURNS/assistant-turn-1" 2>/dev/null | grep -c 'ilk soru' || true)" "0"
expect "the run is not linked to the terminal's hooks" "$(grep '^link=' "$TURNS/assistant-turn-1" 2>/dev/null)" "link=unset"
expect "the second message continues the conversation the CLI named" \
  "$(grep -c -- '--resume side-1' "$TURNS/assistant-turn-2" 2>/dev/null || true)" "1"
expect "the second message" "$(grep '^stdin=' "$TURNS/assistant-turn-2" 2>/dev/null)" "stdin=ikinci soru"
expect "the CLI is asked for its models once" "$(grep -c '"subtype":"initialize"' "$TURNS/model-query" 2>/dev/null || true)" "1"
expect "that run has no hooks and records no session" \
  "$(grep -c -- '--no-session-persistence --strict-mcp-config --settings {"disableAllHooks":true}' "$TURNS/model-query" 2>/dev/null || true)" "1"
expect "it is not linked to the terminal, and ends when it answered" \
  "$(grep -E '^(link=|ended)' "$TURNS/model-query" 2>/dev/null | tr '\n' ' ')" "link=unset ended "
expect "the terminal's own session is untouched" "$(query "$SEVEN" "select agent || '|' || agent_session_id from session;")" "claude-code|e2e-7"

echo "==> Scenario 7b: with context on, the assistant reads the terminal in front"
SEVENB="$WORK/assistant-context"
mkdir -p "$SEVENB/home" "$SEVENB/data"
run_app "$SEVENB" PATH="$SEVEN/bin:/usr/bin:/bin:/usr/sbin:/sbin" KOVAN_AUTOSTART_AGENT=Test \
  KOVAN_ASSISTANT_PROMPT="bağlamlı soru" KOVAN_ASSISTANT_CONTEXT=1
TURNSB="$SEVENB/data/profiles/test/claude"
expect "one message, one run of the CLI" "$(ls "$TURNSB" 2>/dev/null | grep -c '^assistant-turn-')" "1"
expect "the message travels with a context block on standard input" \
  "$(grep -c '<kovan-context kind="agent-terminal"' "$TURNSB/assistant-turn-1" 2>/dev/null || true)" "1"
expect "the terminal's text is in the block" \
  "$(grep -c '^e2e-7 terminali hazır$' "$TURNSB/assistant-turn-1" 2>/dev/null || true)" "1"
expect "the message follows the block" "$(grep -B1 '^link=' "$TURNSB/assistant-turn-1" 2>/dev/null | head -1)" "bağlamlı soru"

# --- 8. Recording hook fixtures: recorder in place of kovan-hook, then the scrubber ------------------
echo "==> Scenario 8: recording and scrubbing hook payloads (scripts/record-hook-fixtures.sh)"
EIGHT="$WORK/record"
PROFILE8="$EIGHT/home/Library/Application Support/Kovan/profiles/test/claude"
mkdir -p "$EIGHT/bin" "$PROFILE8"
printf '%s\n' '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\"${KOVAN_HOOK:-true}\" claude Stop"}]}]}}' \
  >"$PROFILE8/settings.json"
cp "$PROFILE8/settings.json" "$EIGHT/settings.original"
cat >"$EIGHT/bin/claude" <<'EOF'
#!/bin/sh
# Stand-in for the Claude Code CLI: sends payloads full of things that must not reach a fixture.
[ "${1:-}" = "--version" ] && { echo "9.9.9 (Claude Code)"; exit 0; }
sid=5f0c2d1e-aaaa-4bbb-8ccc-123456789abc
tp="$CLAUDE_CONFIG_DIR/projects/x/$sid.jsonl"
send() { printf '%s' "$2" | "$KOVAN_HOOK" claude "$1"; }
send SessionStart "{\"session_id\":\"$sid\",\"transcript_path\":\"$tp\",\"cwd\":\"$PWD\",\"hook_event_name\":\"SessionStart\",\"source\":\"startup\",\"model\":\"claude-opus-5-5\"}"
send UserPromptSubmit "{\"session_id\":\"$sid\",\"cwd\":\"$PWD\",\"hook_event_name\":\"UserPromptSubmit\",\"prompt\":\"gizli istem gizli@ornek.com\"}"
send PreToolUse "{\"session_id\":\"$sid\",\"cwd\":\"$PWD\",\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls $PWD\"},\"tool_use_id\":\"toolu_ABC\"}"
send PreToolUse "{\"session_id\":\"$sid\",\"cwd\":\"$PWD\",\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$PWD/test_hesap.py\",\"content\":\"dosya içeriği\"}}"
send PostToolUse "{\"session_id\":\"$sid\",\"cwd\":\"$PWD\",\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls\"},\"tool_response\":{\"stdout\":\"$LOGNAME dosyaları\",\"interrupted\":false}}"
sleep 1
send StatusLine "{\"session_id\":\"$sid\",\"model\":{\"id\":\"claude-opus-5-5\",\"display_name\":\"Opus\"},\"workspace\":{\"current_dir\":\"$PWD\"}}" >"$CLAUDE_CONFIG_DIR/../statusline.out"
send Stop "{\"session_id\":\"$sid\",\"hook_event_name\":\"Stop\",\"last_assistant_message\":\"$HOME yanıtı\"}"
sleep 1
send StatusLine "{\"session_id\":\"$sid\",\"model\":{\"id\":\"claude-sonnet-5-5\",\"display_name\":\"Sonnet\"},\"workspace\":{\"current_dir\":\"$PWD\"}}" >/dev/null
EOF
chmod +x "$EIGHT/bin/claude"
OUT8="$EIGHT/out"
env -u CLAUDE_CONFIG_DIR -u KOVAN_HOOK HOME="$EIGHT/home" LOGNAME=e2elogin USER=e2elogin \
  PATH="$EIGHT/bin:/usr/bin:/bin:/usr/sbin:/sbin:$(dirname "$(command -v python3)")" \
  "$ROOT/scripts/record-hook-fixtures.sh" claude "$PROFILE8" --out "$OUT8" --no-resume </dev/null \
  >"$EIGHT/record.log" 2>&1 || { echo "  FAIL the recording script failed (see $EIGHT/record.log)"; failures=$((failures + 1)); }

expect "fixtures per event and variant" "$(LC_ALL=C ls "$OUT8" 2>/dev/null | tr '\n' ' ')" \
  "PostToolUse.json PreToolUse.Write.json PreToolUse.json SOURCE.txt SessionStart.json StatusLine.early.json StatusLine.json Stop.json UserPromptSubmit.json "
expect "the status line shows that recording is on" "$(cat "$PROFILE8/../statusline.out" 2>/dev/null)" "● Kovan hook kaydı"
expect "nothing from the home directory" "$(grep -rl "$EIGHT/home" "$OUT8" 2>/dev/null | wc -l | tr -d ' ')" "0"
expect "nothing of the login name" "$(grep -rl 'e2elogin' "$OUT8" 2>/dev/null | wc -l | tr -d ' ')" "0"
expect "no e-mail address, prompt or file content" \
  "$(grep -rlE 'gizli|dosya içeriği|ornek\.com' "$OUT8" 2>/dev/null | wc -l | tr -d ' ')" "0"
expect "the session id becomes a placeholder, also inside paths" \
  "$(python3 -c 'import json,sys; p=json.load(open(sys.argv[1])); print(p["session_id"], p["transcript_path"].endswith(p["session_id"] + ".jsonl"), p["cwd"])' "$OUT8/SessionStart.json" 2>/dev/null)" \
  "00000000-0000-4000-8000-000000000001 True /Users/kovan/project"
expect "the first and the last status line" \
  "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["model"]["id"], json.load(open(sys.argv[2]))["model"]["id"])' "$OUT8/StatusLine.early.json" "$OUT8/StatusLine.json" 2>/dev/null)" \
  "claude-opus-5-5 claude-sonnet-5-5"
expect "events that never arrived are listed" "$(grep -c 'never received: PostToolUseFailure, PermissionRequest, Notification, StopFailure, SessionEnd' "$OUT8/SOURCE.txt" 2>/dev/null || true)" "1"
expect "the profile's configuration is untouched" "$(cmp -s "$EIGHT/settings.original" "$PROFILE8/settings.json" && echo same || echo different)" "same"

# --- 9. The browser, driven by the agent through the real CLI ---------------------------------------
echo "==> Scenario 9: the agent drives the browser with kovan browser"
NINE="$WORK/browser"
mkdir -p "$NINE/home" "$NINE/bin" "$NINE/data" "$NINE/site"
swift build --package-path "$ROOT/Tools/kovan-cli" --product kovan >/dev/null
CLI="$(swift build --package-path "$ROOT/Tools/kovan-cli" --show-bin-path)/kovan"
cat >"$NINE/site/index.html" <<'EOF'
<!doctype html><meta charset="utf-8"><title>Görevler</title>
<form onsubmit="event.preventDefault(); ekle()"><input id="g" aria-label="Görev"><button>Ekle</button></form>
<ul id="l"></ul><button onclick="if (confirm('Silinsin mi?')) l.innerHTML = ''">Temizle</button>
<a href="/yardim.html" target="_blank">Yardım</a>
<script>function ekle() { l.innerHTML += "<li>" + g.value + "</li>"; } console.error("API yok");</script>
EOF
echo '<!doctype html><meta charset="utf-8"><title>Yardım</title><h1>Yardım sayfası</h1>' >"$NINE/site/yardim.html"
cat >"$NINE/bin/claude" <<'EOF'
#!/bin/sh
# Stand-in for the Claude Code CLI: an agent that works on a page. References come from the page's tree.
case " $* " in *" --input-format stream-json "*) exit 0 ;; esac
cd "$HOME/.."
b() { name="$1"; shift; "$KOVAN_CLI" browser "$@" >"out-$name" 2>&1; }
ref() { sed -n "s/.*$1.*\[ref=\(e[0-9]*\)\].*/\1/p" out-open | head -1; }
b open open "$SITE_PORT" --snapshot
b fill fill "$(ref 'textbox "Görev"')" "Süt al" --submit --snapshot
b clear click "$(ref 'button "Temizle"')"
b help click "$(ref 'link "Yardım"')" --snapshot
b tabs tabs
b first tab t1
b console console
b picture screenshot page.jpg
sleep 30
EOF
chmod +x "$NINE/bin/claude"
# The server picks a free port and says which.
python3 -u -c '
import functools, http.server, sys
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
print(server.server_port, flush=True)
server.serve_forever()' "$NINE/site" >"$NINE/port" 2>/dev/null &
SERVER=$!
for _ in $(seq 1 40); do [ -s "$NINE/port" ] && break; sleep 0.1; done
run_app "$NINE" PATH="$NINE/bin:/usr/bin:/bin:/usr/sbin:/sbin" KOVAN_AUTOSTART_AGENT=Test KOVAN_CLI_PATH="$CLI" \
  SITE_PORT="$(cat "$NINE/port")"
kill "$SERVER" 2>/dev/null || true
has() { grep -c -- "$2" "$NINE/out-$1" 2>/dev/null || true; }
expect "open answers with the page" "$(has open 'textbox "Görev" \[ref=')" "1"
expect "a filled and sent form comes back in the same step" "$(has fill 'text "Süt al"')" "1"
expect "a confirm is dismissed and reported" "$(has clear 'confirm "Silinsin mi?" — dismissed')" "1"
expect "a new tab becomes the agent's" "$(has help 'a new tab opened and is the current one: t2')" "1"
expect "and its page is read at once" "$(has help 'heading "Yardım sayfası"')" "1"
expect "the tabs are listed" "$(has tabs '^t2 .*yardim.html — Yardım \[current\] \[shown\]$')" "1"
expect "the console is read" "$(has console '^\[error\] API yok$')" "1"
expect "the picture is a JPEG" "$(head -c 2 "$NINE/page.jpg" 2>/dev/null | xxd -p)" "ffd8"

echo "==> Results in $WORK (window.png in each scenario directory)"
if [ "$failures" -gt 0 ]; then
  echo "FAILED: $failures check(s)"
  exit 1
fi
echo "PASSED"
