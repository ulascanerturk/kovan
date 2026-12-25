#!/bin/bash
# The whole-tree quality gate in one command: stops at the first step that fails and exits non-zero,
# so a merge can depend on its exit status instead of on reading the output.
#
#   scripts/gate.sh          format, lint, every package's tests, app tests, app build, isolation, vault
#   scripts/gate.sh --e2e    the same, then the end-to-end agent check (opens a window for a few seconds)
#   scripts/gate.sh --perf   the same, then the performance gate against `main` (ADR-0037; several minutes,
#                            its windows come to the front). Both options may be given.
#
# A test run that ends without a "Test run with … passed" line counts as failed even with exit status 0:
# a test process that dies quietly must not look green.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

fail() {
  echo "GATE FAILED: $1" >&2
  exit 1
}

step() { echo "==> $1"; }

step "swift-format"
out="$(swift format lint --strict --recursive App AppTests Packages Tools 2>&1)" || { echo "$out" | head -20; fail "swift-format"; }
[ -z "$out" ] || { echo "$out" | head -20; fail "swift-format reported findings"; }

step "SwiftLint"
out="$(swiftlint lint --strict --quiet 2>&1)" || { echo "$out" | head -20; fail "SwiftLint"; }
[ -z "$out" ] || { echo "$out" | head -20; fail "SwiftLint reported findings"; }

run_tests() { # run_tests <label> <swift test arguments…>
  local label="$1"
  shift
  local log
  log="$(mktemp "${TMPDIR:-/tmp}/kovan-gate.XXXXXX")"
  swift test "$@" >"$log" 2>&1
  local status=$?
  local summary
  summary="$(sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "Test run with [0-9]+ tests? in [0-9]+ suites? passed" | tail -1)"
  if [ "$status" -ne 0 ] || [ -z "$summary" ]; then
    sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "error:|recorded an issue|✘|Test run with" | head -20
    rm -f "$log"
    fail "tests: $label"
  fi
  rm -f "$log"
  echo "    $label: ${summary#*Test run with }"
}

step "Package tests"
for package in KovanCore KovanPersistence KovanSecurity KovanTerminal KovanIPC KovanAgents KovanUI; do
  run_tests "$package" --package-path "Packages/$package"
done

step "App tests"
run_tests "KovanAppTests"

step "App build"
swift build --product Kovan 2>&1 | grep -E "error" | head -20
[ "${PIPESTATUS[0]}" -eq 0 ] || fail "swift build --product Kovan"

step "kovan-hook build (release)"
swift build -c release --package-path Tools/kovan-hook >/dev/null 2>&1 || fail "kovan-hook build"

step "kovan CLI tests and build (release)"
run_tests "kovan-cli" --package-path Tools/kovan-cli
swift build -c release --package-path Tools/kovan-cli --product kovan >/dev/null 2>&1 || fail "kovan CLI build"

step "Simulator helper tests and build (release)"
run_tests "kovan-simbridge" --package-path Tools/kovan-simbridge
swift build -c release --package-path Tools/kovan-simbridge --product kovan-simbridge >/dev/null 2>&1 ||
  fail "simulator helper build"

step "Isolation rules"
if grep -rnE "^import (AppKit|SwiftUI|Cocoa|UIKit|Metal|MetalKit)" Packages/KovanCore/Sources; then
  fail "KovanCore imports a UI framework"
fi
if grep -rln "import SwiftTerm" App Packages --include='*.swift' --exclude-dir=.build | grep -v "^Packages/KovanTerminal/"; then
  fail "SwiftTerm imported outside KovanTerminal"
fi
if grep -rlnE "^import (KovanPersistence|KovanSecurity|KovanIPC|GRDB|SwiftTerm|UserNotifications)" Packages/KovanUI/Sources; then
  fail "KovanUI imports infrastructure"
fi
# ADR-0022: Kovan's one HTTP request (a local model server's list, loopback only) lives in one file.
# ADR-0028: the browser host makes no request of its own, but a WebKit delegate method it implements
# answers with `URLSession.AuthChallengeDisposition`; that type name, in that file, is the one exception.
if grep -rnE "URLSession|NWConnection|CFNetwork|^import Network" App Packages Tools --include='*.swift' \
  --exclude-dir=.build --exclude-dir=Tests |
  grep -v "^Packages/KovanAgents/Sources/KovanAgents/Local/LocalModelClient.swift:" |
  grep -vE "^Packages/KovanUI/Sources/KovanUI/Browser/BrowserWebHost.swift:[0-9]+:.*URLSession\.AuthChallengeDisposition"; then
  fail "network code outside LocalModelClient.swift (ADR-0022)"
fi
# ADR-0024: the user's gh (a request to GitHub, only while the user shows pull requests) runs from one file.
if grep -rlnE '"(/opt/homebrew/bin/gh|/usr/local/bin/gh)"' App Packages Tools --include='*.swift' \
  --exclude-dir=.build --exclude-dir=Tests |
  grep -v "^Packages/KovanTerminal/Sources/KovanTerminal/Changes/GitHubPullRequestReader.swift$"; then
  fail "gh run outside GitHubPullRequestReader.swift (ADR-0024)"
fi
# ADR-0021, ADR-0028: web views live in the editor host (bundled pages only) and the browser host
# (loopback addresses only, no bridge to the app); nothing else imports WebKit.
if grep -rlnE "^import WebKit" App Packages Tools --include='*.swift' --exclude-dir=.build --exclude-dir=Tests |
  grep -vE "^Packages/KovanUI/Sources/KovanUI/(Editor/EditorWebHost|Editor/EditorSchemeHandler|Browser/BrowserWebHost)\.swift$"; then
  fail "WebKit imported outside the editor and browser hosts (ADR-0021, ADR-0028)"
fi

# ADR-0034: the iOS simulator's undocumented frameworks are named, opened and called in the helper
# process only; Kovan's own process and packages never mention them.
# (`simctl` prints runtime identifiers that begin with "com.apple.CoreSimulator"; those are not the framework.)
if grep -rlnE "SimulatorKit|CoreSimulator\.framework|IndigoHID|SimServiceContext|SimDevice(Screen|LegacyHID)" \
  App Packages Tools \
  --include='*.swift' --exclude-dir=.build |
  grep -v "^Tools/kovan-simbridge/"; then
  fail "simulator frameworks named outside Tools/kovan-simbridge (ADR-0034)"
fi

step "Xcode project embeds kovan-hook"
# The Xcode build is what the lead runs: without the helper in Contents/Helpers no hook reaches the app.
grep -q 'dstPath = Contents/Helpers;' Kovan.xcodeproj/project.pbxproj \
  && grep -q 'kovan-hook in Embed Helpers' Kovan.xcodeproj/project.pbxproj \
  || fail "Kovan.xcodeproj does not embed kovan-hook in Contents/Helpers"
# Without the CLI in Contents/Helpers/bin sessions get no `kovan` (ADR-0025).
grep -q 'dstPath = Contents/Helpers/bin;' Kovan.xcodeproj/project.pbxproj \
  && grep -q 'kovan in Embed CLI' Kovan.xcodeproj/project.pbxproj \
  || fail "Kovan.xcodeproj does not embed the kovan CLI in Contents/Helpers/bin"
# Without the helper under XPCServices the simulator pane has nothing to talk to (ADR-0034).
grep -q 'dstPath = "$(CONTENTS_FOLDER_PATH)/XPCServices";' Kovan.xcodeproj/project.pbxproj \
  && grep -q 'KovanSimulatorBridge.xpc in Embed XPC Services' Kovan.xcodeproj/project.pbxproj \
  || fail "Kovan.xcodeproj does not embed the simulator helper in Contents/XPCServices"

step "Shell scripts"
for script in scripts/*.sh; do
  bash -n "$script" || fail "syntax: $script"
done

step "Homebrew cask"
ruby -c packaging/homebrew/kovan.rb >/dev/null || fail "syntax: packaging/homebrew/kovan.rb"

step "Public export tools"
bash scripts/test-public-export.sh >/dev/null || fail "scripts/test-public-export.sh"

step "Performance judging"
out="$(python3 scripts/test-perf.py 2>&1)" || { echo "$out" | tail -20; fail "scripts/test-perf.py"; }

step "Vault links"
# The public copy of the repository carries no vault (ADR-0026); there is nothing to check.
if [ -d kovan-vault ]; then
  out="$(python3 scripts/vault.py check 2>&1 | tail -1)"
  echo "    $out"
  case "$out" in
    *" 0 error(s)"*) ;;
    *) fail "vault check" ;;
  esac
else
  echo "    skipped: no kovan-vault/ (public copy)"
fi

if [[ " $* " == *" --e2e "* ]]; then
  step "End-to-end agent check"
  out="$(bash scripts/e2e-agent.sh 2>&1)" || { echo "$out" | grep -E "FAIL" | head -20; fail "scripts/e2e-agent.sh"; }
  echo "    $(echo "$out" | tail -1)"
fi

if [[ " $* " == *" --perf "* ]]; then
  step "Performance gate"
  # Its own lines tell which measure failed, so they are shown as they come.
  scripts/perf-gate.sh || fail "scripts/perf-gate.sh"
fi

echo "GATE PASSED"
