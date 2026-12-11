---
title: Integration Map — KovanAgents, KovanIPC and helper binaries
type: map
project: integration
domains: [agent-adapters, event-bridge, approval, accounts, session-state, security]
status: scaffolded
updated: 2026-12-11
source_commit: 51b9582
description: Inventory of the agent integration layer — AgentAdapter contract, the four adapters, per-CLI event mapping, hook installation, IPC message schema v1, EventBridge, kovan-hook and kovan CLI, model catalog, contract fixtures. Not scaffolded; all entries planned from the SDD.
aliases: [Entegrasyon haritası, Adaptör haritası]
tags: [type/map, project/integration]
related: ["[[methodology]]", "[[core-map]]", "[[HOME]]"]
---
# Integration Map — KovanAgents, KovanIPC and helper binaries (`Packages/`, `Tools/`)

> [!info] Bakım
> Updated after every change in `Packages/KovanAgents/**`,
> `Packages/KovanIPC/**`, `Tools/**`, `Resources/models.json` or `Tests/Fixtures/hooks/**`.
> Do not edit manually without running the workflow. Status: IMPLEMENTED in part —
> adapter contract, Claude Code adapter, hook installer and model catalog exist; the event bridge, `kovan-hook` and the other adapters follow.

Standards: [[methodology#Agent Integration Standards (Adapters, IPC, kovan-hook)]].

> [!warning] CLI ayrıntıları doğrulanmalı
> The CLI behaviour below is what the design documents as of December 2026; it must be
> re-verified by the phase 0 contract tests ([[ROADMAP#^f0-agt-01]], [[ROADMAP#^f0-agt-02]], [[ROADMAP#^f0-agt-03]]).

## Stack

| Component | Planned (source/ADR) | Installed (Package.swift) |
|---|---|---|
| Language | Swift 6, strict concurrency | — |
| Integration strategy | hooks first — [[0005-hook-first-agent-integration]] | — |
| IPC | Unix domain socket + JSON Lines — [[0006-unix-socket-jsonl-ipc]] | — |
| `kovan-hook` | SwiftPM executable, statically linked, minimal Foundation — [[sdd#11.1 Tasarım ilkeleri]] | — |
| `kovan` CLI | optional, phase 3 — [[sdd#5.2 Süreç modeli]] | — |
| Tests | contract tests over recorded fixtures — [[sdd#21.3 Adaptör sözleşme testleri]] | — |

## Package Layout

```
Packages/KovanAgents/                 KovanCore only
├── Sources/KovanAgents/
│   ├── Adapter/AgentAdapter.swift     AgentAdapter, AgentLaunchPlan, ModelSwitchStrategy, ApprovalCapability,
│   │                                  HookInstallOptions, HookInstallReport, AgentAdapterError, AdapterRegistry
│   ├── Adapter/HookConfigurationSupport.swift   what the hook installers share (recognising and removing Kovan's entries)
│   ├── Adapter/Transcript.swift       `transcript_path` of a payload, marker-filtered line parsing, `ContextUsage` from token counts
│   ├── Adapter/TranscriptUsageReader.swift   actor: new lines of each session's transcript since the last read
│   ├── Claude/                        ClaudeCodeAdapter, ClaudeEventNormalizer, ClaudeHookInstaller, ClaudeTranscript,
│   │                                  ClaudeAccountDiscovery (+ ExistingClaudeAccount): accounts that already exist in a home directory
│   ├── Codex/                         CodexAdapter, CodexEventNormalizer, CodexHookInstaller, CodexTranscript
│   ├── Catalog/ModelCatalog.swift     ModelCatalog, CatalogModel, CatalogError
│   ├── Profiles/ProfileDirectories.swift   per-profile configuration directories under a base the app chooses
│   ├── Launch/AgentLauncher.swift     AgentLaunchPlan → SpawnSpec through the login shell; secrets from SecretStore
│   └── Resources/models.json          bundled catalog (copied resource)
└── Tests/KovanAgentsTests/            contract, adapter, installer and catalog tests; Fixtures/hooks/claude-code/2.1.339-docs/, Fixtures/hooks/codex/docs-2026-12/
Packages/KovanIPC/                    KovanCore; two products
├── Sources/KovanIPCWire/             Foundation-free: Wire constants, WireJSON, WireEnvelope (shared with kovan-hook)
├── Sources/KovanIPC/                 HookEventMessage, DecisionMessage, SessionRegistry, EventBridge, SocketServer,
│                                     DecisionResponder, BridgeDiagnostics
└── Tests/KovanIPCTests/              44 tests: schema, validation, back-pressure, decisions, hook end to end
Tools/kovan-hook/                     depends on KovanIPCWire only; Darwin / libc, no Foundation
```

`[PLANNED]`: `Tools/kovan-cli/`, Gemini / generic adapters.

## Adapter Contract

`Adapter/AgentAdapter.swift` — [[sdd#10.1 Adaptör sözleşmesi]].

| Member | Purpose |
|---|---|
| `kind`, `minimumCLIVersion` | which agent; the CLI version the adapter was written against |
| `matches(_:)` | recognises an agent process the user started by hand |
| `hasAssistantMode`, `assistantPlan(profile:model:turn:) -> AgentLaunchPlan?`, `assistantReply(from:) -> AssistantReply?` | the side assistant ([[0015-side-assistant-headless-cli]]): one terminal-less run per message; defaults say "none". Claude Code (2026-12-11): `claude --print --output-format stream-json --verbose --tools Read,Glob,Grep --strict-mcp-config [--model …] (--session-id <uuid> \| --resume <id>)` — read-only by its tool set, no user MCP servers, no plan mode; the reply read from the last `result` event (`result`, `session_id`, `is_error`; a single JSON value is read too); Codex (2026-12-11, [[ROADMAP#^f3-agt-03]]): `codex exec --json --sandbox read-only --skip-git-repo-check [--model …] [resume <thread>] -`, the reply read from the JSON Lines events (`thread.started.thread_id`, last `item.completed` with `item.type == "agent_message"`, `turn.failed` / `error` → error); the first turn's UUID is not passed (Codex names the thread). `assistantProgress(fromLine:) -> AssistantProgress?` (2026-12-11): what a streamed line says the turn is doing — Claude `assistant` events (thinking, `Read` → reading, `Glob` / `Grep` → searching, other tools, text → answering), Codex `item.*` (`reasoning`, `command_execution`, `mcp_tool_call`, `web_search`, `agent_message`) |
| `modelListPlan(profile:) -> AgentLaunchPlan?`, `models(fromListing:) -> [CatalogModel]` | the CLI's own model list (2026-12-11); defaults "none". Codex: `codex debug models` → `models[]` with `visibility == "list"`, ordered by `priority` (slug, `display_name`, `context_window`) |
| `launchPlan(profile:model:resume:) -> AgentLaunchPlan` | command line (bare command name allowed), non-secret environment additions, secrets by `KeychainRef`, and `removedEnvironment` — variables the CLI must not inherit; `AgentLauncher` drops them from the child's environment and again with `env -u …` in front of the command, because the shell's startup files may export them |
| `installHooks(into:options:)`, `uninstallHooks(from:options:)` → `HookInstallReport` | idempotent, reversible; `dryRun` for the diff (`before` / `after` / `isChange` / `backupFile`) |
| `normalize(_:) -> [AgentEvent]` | raw hook event → normalized events; tolerant of unknown events and fields |
| `infer(from:current:)` | fallback event from a terminal signal |
| `transcriptPath(in:) -> URL?`, `transcriptEvents(from: [Data]) -> [AgentEvent]` | the CLI's own session transcript a hook payload names (`transcript_path`: absolute, `.jsonl`) and the `modelChanged` / `contextUpdated` events in its new lines; defaults say "none". Claude Code and Codex implement both — [[sdd#14.4 Kullanım göstergeleri]] |
| `modelSwitchStrategy(to:)`, `approvalCapability` | how the model is switched and how a decision reaches the CLI |
| `decisionOutput(for:request:)` | the exact stdout text the CLI's hook protocol expects for a decision |

`AdapterRegistry.standard` holds the adapters of the build and finds one by `AgentKind` or by process.

**Launching.** `AgentLauncher(secrets:).spawnSpec(for:shellPath:baseEnvironment:workingDirectory:)` turns a plan into a `SpawnSpec`: `<login shell> -i -c 'exec <quoted command>'` with `argv[0]` = `-<shell>`, the plan's environment over the session environment, and each secret read from the `SecretStore` at that moment. A missing secret stops the launch; the error names only the variable.

**Profile directories.** `ProfileDirectories(baseDirectory:)` proposes `<base>/<slug>/<agent folder>` (`claude`, `codex`, `gemini`), creates it with mode 0700 and removes only directories inside the base. Slugs fold Turkish letters ("Şirket Hesabı" → `sirket-hesabi`).

## Adapters

| Adapter | Status | Isolation | Hook target | Model switch | Approval |
|---|---|---|---|---|---|
| `ClaudeCodeAdapter` | implemented | `CLAUDE_CONFIG_DIR` = the profile's directory | `<dir>/settings.json` (`hooks` + chained `statusLine`) | `/model <id>` typed into the CLI | `PermissionRequest` hook output |
| `CodexAdapter` | implemented from the documentation ([[sdd#10.4 Codex CLI adaptörü]]) | `CODEX_HOME` = the profile's directory | `<dir>/hooks.json` (`config.toml` is never touched) | `/model <id>` typed into the CLI | `PermissionRequest` hook output |
| Gemini CLI | [PLANNED] — [[sdd#10.5 Gemini CLI adaptörü]] | API key in the environment (Q3) | — | — | Q4 |
| Generic | [PLANNED] — [[sdd#10.6 Generic adaptör]] | — | none | — | none |

Codex details: launch `codex [--model <id>]` or `codex resume <session> [--model <id>]`; processes match by name `codex` or a `node` path containing `@openai/codex`; the model comes from the `model` field of `SessionStart` (catalog lookup, else the id) — codex-cli 0.175 does not send it — and from the rollout file; context comes only from the rollout file (no status-line feed exists, so there are no account usage events); `notify` is not chained (it passes JSON as an argument, not on stdin). Codex runs a hook only after the user reviewed and trusted it (`/hooks`); Kovan never passes `--dangerously-bypass-hook-trust`.

Existing Claude accounts ([[sdd#10.3 Claude Code adaptörü]] "Mevcut hesabı bağlama"): `ClaudeAccountDiscovery.accounts(home:)` lists `~/.claude` and `~/.claude-*` that look like configuration directories; `resolve(_:home:)` takes a short code (`claude-work`, `work`), a `~/` path or an absolute path; only `oauthAccount.emailAddress` and `organizationName` are read from the CLI's state file. `ClaudeCodeAdapter.launchPlan` removes `accountOverridingVariables` (API key, auth and OAuth tokens, custom headers and base URL, Bedrock / Vertex / Foundry switches, …) unless the profile provides them itself, and does not name the CLI's default directory `~/.claude` (it removes `CLAUDE_CONFIG_DIR` instead).

Claude Code details: launch `claude [--model <id>] [--resume <session>]`; processes match by name `claude`, by executable path, or by an `@anthropic-ai/claude-code` argument; tested against the documentation of CLI 2.1.339.

## Event Mapping

### Claude Code — implemented (`ClaudeEventNormalizer`), field names from the hooks reference and the status line page

| Claude Code event | Fields read | Kovan event |
|---|---|---|
| `SessionStart` | `session_id`, `source` (`startup` / `resume` / `clear` / `compact`; others → unknown), `model` (optional) | `sessionStarted` |
| `UserPromptSubmit` | `prompt` | `promptSubmitted` |
| `PreToolUse` | `tool_name`, `tool_input.command` (first three words), `tool_input.file_path` (extension only) | `toolWillRun` |
| `PostToolUse` / `PostToolUseFailure` | `tool_name` | `toolDidRun(ok: true / false)` |
| `PermissionRequest` | `tool_name`, `tool_input.command` (first line) or path, `tool_input.description`, id from `tool_use_id` / `prompt_id` | `approvalRequested` |
| `Notification` | `notification_type`: `permission_prompt` → `approvalRequested` (fallback); `idle_prompt`, `agent_needs_input`, `elicitation_*dialog` → `awaitingInput`; others with a message → `notification` | — |
| `Stop` | — | `turnCompleted` |
| `StopFailure` | `error`, `error_details` | `turnFailed` |
| `SessionEnd` | `reason` | `sessionEnded` |
| `PreCompact` | — | `compacting` |
| Transcript (`transcript_path` of every payload, read by `TranscriptUsageReader` in `App/AgentServices.swift`) | last `"type":"assistant"` line not `isSidechain` and not `<synthetic>`: `message.model`, `message.usage.input_tokens + cache_creation_input_tokens + cache_read_input_tokens`; window from the catalog, else 200 000, 1 000 000 once the usage exceeds it (`ClaudeTranscript`) | `modelChanged`, `contextUpdated` (no cost) |
| `StatusLine` (bridge) | `model.id`, `model.display_name`, `context_window.total_input_tokens` / `context_window_size` / `used_percentage`, `cost.total_cost_usd`, `rate_limits.five_hour` / `seven_day` / `spend_limit` (`used_percentage`, `resets_at`) | `modelChanged`, `contextUpdated`, `accountUsageUpdated` |

Prompt text and tool inputs are reduced to what classification needs before they leave the adapter. Codex mapping (`CodexEventNormalizer`): `SessionStart` → `sessionStarted`, `UserPromptSubmit` → `promptSubmitted`, `PreToolUse` / `PostToolUse` → `toolWillRun` / `toolDidRun`, `PermissionRequest` → `approvalRequested`, `PreCompact` → `compacting`, `Stop` → `turnCompleted`, `SessionEnd` → `sessionEnded`; from the rollout file (`CodexTranscript`) `turn_context.payload.model` → `modelChanged` and `event_msg` `token_count` (`info.last_token_usage.total_tokens`, `info.model_context_window`) → `contextUpdated`; a `fork` start source maps to `unknown` (`StartSource` has no such case). `[PLANNED]`: mapping for Gemini — [[sdd#10.5 Gemini CLI adaptörü]].

## Hook Installation

`ClaudeHookInstaller` — `<CLAUDE_CONFIG_DIR>/settings.json`.

- **Events:** `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop`, `StopFailure`, `SessionEnd`; `matcher: "*"` on the four tool events. `PostToolUseFailure` is there so that an approval given in the terminal for a tool that then fails does not leave the session waiting.
- **Command:** `"${KOVAN_HOOK:-true}" claude <Event>`, `timeout` 5 s. Outside Kovan the variable is unset and the command is `true` — no output, exit 0. With approvals from Kovan enabled, `PermissionRequest` gets `--decision-timeout <ms>` and a matching hook timeout.
- **Status line:** `if [ -x "${KOVAN_HOOK:-}" ]; then "$KOVAN_HOOK" claude StatusLine --chain '<user command>'; else <user command>; fi` — the user's status line keeps working inside and outside Kovan.
- **Identity:** Kovan's entries are recognised by `KOVAN_HOOK` in their command; nothing else is ever removed.
- **Safety:** idempotent (a second install changes nothing); the file is written atomically; the previous file is copied to `settings.json.kovan-backup`; a file that is not valid JSON is refused and left untouched; `dryRun` returns the before / after text for the diff. The user's original status line is remembered in `.kovan-hooks.json` and restored by `uninstallHooks`.
- **Backup and remembered status line (2026-12-09):** the backup is written only from a file that has none of Kovan's entries — a reinstall or an uninstall never replaces it, so it always holds the user's own file. The user's status line is remembered afresh at every install that finds one that is not Kovan's (or none), so a status line the user sets later is chained by the following installs and comes back on removal. Uninstalling from a profile without a settings file creates none.
- **Formatting:** the file is rewritten with sorted keys and pretty printing — the diff shows that once.

`CodexHookInstaller` — `<CODEX_HOME>/hooks.json`, with the same guarantees (dry run, idempotent, atomic write, `hooks.json.kovan-backup`, the user's entries and unknown keys preserved, uninstall never creates the file). Events: `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PermissionRequest`, `PreCompact`, `Stop`, `SessionEnd`; `matcher: ".*"` on the three tool events (the Codex matcher is a regular expression). Command `"${KOVAN_HOOK:-true}" codex <Event>`; `timeout` in seconds — 5, and 2 for `SessionEnd` (the documented maximum is 3).

## IPC Message Schema

Schema v1 — [[sdd#11.3 Mesaj şeması (JSON Lines, sürüm 1)]]; one JSON object per line.

Request (`kovan-hook` → Kovan), `payload` embedded as the CLI wrote it:

```json
{"v":1,"type":"hook_event","session":"7E0C…","token":"…","agent":"claude","event":"PreToolUse","pid":48211,"ppid":48190,"ts":1765196400.123,"wantsDecision":true,"payload":{"tool_name":"Bash"}}
```

Response (only when a decision was asked for):

```json
{"decision":"allow","reason":"…","scope":"once","stdout":"{\"hookSpecificOutput\":…}","type":"decision","v":1}
```

- `decision`: `allow | deny | ask`; `scope`: `once | session`.
- `stdout` (additive, optional): the exact text the CLI's hook protocol expects, produced by the adapter (`AgentAdapter.decisionOutput`). `kovan-hook` prints it verbatim and knows no CLI format.
- `HookEventMessage.decode(line:)` keeps the payload as raw bytes; unknown fields are ignored; a wrong `v` or `type` is rejected and counted. `agent` maps `claude` / `claude-code`, `codex`, `gemini` / `gemini-cli`; anything else is `generic`.
- A payload that is not JSON is sent as a JSON string; raw line breaks inside it become spaces; stdin is capped at 1 MiB.

## EventBridge

`actor EventBridge(socketURL:sessions:configuration:)` — [[sdd#11.4 Sunucu (EventBridge)]].

| Aspect | Implementation |
|---|---|
| Socket | `AF_UNIX` stream; parent directory created 0700; socket `chmod` 0600; a stale socket file is removed only when nothing answers on it; a non-socket file at the path is never removed |
| Connection | one request per connection; the server closes after a non-decision line (the hook waits for that close inside its budget, so `LOCAL_PEERPID` is read while the client is alive) |
| Validation order | parse → version → session registered → token (constant time) → peer pid check (injected `PeerValidator`) → deliver. Each rejection is counted by reason; nothing of a rejected message is logged |
| Delivery | `events: AsyncStream<BridgeEvent>` — `session`, `raw: RawHookEvent`, `peerPID`, `responder: DecisionResponder?`; per-session order kept |
| Back-pressure | 256 events per session; on overflow the oldest event with a coalescable name is dropped, else the oldest |
| Decisions | `DecisionResponder.respond(_:)` at most once, on the asking connection; after `decisionTimeout` (default 30 s) the bridge answers `ask` without `stdout` |
| Limits | line ≤ 1 MiB + envelope, silent client timed out after 5 s, 128 connections |
| Diagnostics | `BridgeDiagnostics`: accepted, rejected by reason, dropped, decisions sent / timed out / undeliverable |

`SessionRegistry`: `register(session:token:)`, `unregister`, `authenticate` → accepted / unknown session / bad token. The bridge does not know adapters or the process inspector: normalization and the peer check are composed by the app — `App/AgentServices.swift`, see [[app-map#Stores & Services]]. There the bridge runs with `PostToolUse` as the coalescable event and the socket at `<data dir>/run/kovan.sock` (a short path in the user's temporary directory when that is too long). `scripts/e2e-agent.sh` exercises the whole path — installed hook commands, `kovan-hook`, bridge, peer check, adapter, store, database — with a stand-in `claude` script; it is not part of the quality gate (it opens a window).

## Helper Binaries

| Binary | Status | Notes |
|---|---|---|
| `kovan-hook` | implemented | `kovan-hook <agent> <event> [--chain '<command>'] [--decision-timeout <ms>]`. Exit code always 0, including on bad arguments, missing environment, an unreachable socket and internal failures (crash signals exit 0 too). Stdout carries only a decision's `stdout` text or the chained command's output. 20 ms connect budget, 50 ms total without a decision. `--chain` runs the command with the same stdin through `/bin/sh -c` and does not propagate its exit status |
| `kovan` CLI | [PLANNED] | optional |

Measured (release, 200 runs, including process spawn; bare `/usr/bin/true` is p50 2.5 ms): no-environment path p50 3.3 ms / p95 4.7 ms; send path p50 3.7 ms / p95 5.3 ms. Size 107 kB. Links only `libSystem`, `libswiftCore`, `libswiftDarwin` — Foundation is stripped with `-dead_strip_dylibs`; check `otool -L` if the hook is ever built another way.

## Model Catalog

`Catalog/ModelCatalog.swift` + `Resources/models.json` (format version 1, the entries of [[sdd#14.2 Model kataloğu]]).

| API | Purpose |
|---|---|
| `ModelCatalog.bundled()` / `init(data:)` | load; an unknown provider is skipped, an unsupported version is an error |
| `models(for:)`, `model(id:)`, `reference(id:)` | lookup; `ModelRef` for a catalog model |
| `shortName(id:displayName:)` | catalog short name, else what the CLI reported |
| `merging(_:)` | user overrides replace by id or add |

The catalog is for display and selection; a model the CLI reports wins. OpenAI list (2026-12-11): the eight models codex-cli 0.175.0 lists as visible (`gpt-6.2-sol` … `gpt-5.6-luna`, with context windows); `gpt-5` was dropped. The side assistant prefers the CLI's own list where the adapter has one (`modelListPlan`). `[PLANNED]`: reading `~/.config/kovan/models.toml`.

## Contract Fixtures

`Packages/KovanAgents/Tests/KovanAgentsTests/Fixtures/hooks/claude-code/2.1.339-docs/` — 16 payloads built from the documented field lists and examples (see `SOURCE.txt` there). They are **not** recordings of a running CLI; recording real, scrubbed payloads is [[ROADMAP#^f0-agt-01]]. The design's top-level `Tests/Fixtures/hooks/` is not used: SwiftPM test resources must live inside the test target.

`…/Fixtures/hooks/codex/docs-2026-12/` — 11 payloads built from the documented field names (its `README.md` lists which fields come from summarised parts of the documentation). Not recordings either — [[ROADMAP#^f0-agt-02]].

**Recording real payloads (2026-12-09):** `scripts/record-hook-fixtures.sh claude|codex <profile dir>` runs the real CLI with `KOVAN_HOOK` pointing at `scripts/hook-recorder.sh`, so the entries Kovan installed hand their stdin to the recorder — the profile's configuration is not changed and Codex's hook trust stays valid. The recorder prints no decision (the CLI's behaviour without one is observed, Q1). `scripts/scrub-hook-fixtures.py` writes one fixture per event and variant to `…/Fixtures/hooks/<agent>/<version>/` (`<Event>.json`, `<Event>.<variant>.json`, `StatusLine.early.json`) with a `SOURCE.txt` listing the events that arrived and the installed ones that never did; it refuses to write a fixture that still contains the home path, the login name or an e-mail address. Every folder without `docs` in its name is checked by `RecordedFixtureTests` (the fields the normalizer reads, the expected `AgentEvent` kind); the chain is exercised with a stand-in CLI by e2e scenario 8. No recording exists yet — the session needs a real account and a TTY, so the lead runs it: [[record-hook-fixtures]], [[2026-12-09-test-integration-f0-hook-fixture-recording]].

## Quality Gate

Defaults until the sub-project is scaffolded:

```bash
swift format lint --strict --recursive Packages/KovanAgents Packages/KovanIPC Tools
swiftlint lint --strict Packages/KovanAgents Packages/KovanIPC Tools
swift test --package-path Packages/KovanAgents
swift test --package-path Packages/KovanIPC
swift build -c release --package-path Tools/kovan-hook
swift build -c release --package-path Tools/kovan-cli       # ONLY once the optional CLI exists
env -u KOVAN_SESSION_ID -u KOVAN_TOKEN -u KOVAN_SOCKET "$(swift build -c release --package-path Tools/kovan-hook --show-bin-path)/kovan-hook" claude PreToolUse </dev/null; echo "exit=$?"
python3 -m json.tool Resources/models.json >/dev/null
```

## Known Issues / Gotchas

- [ ] [REVIEW NEEDED] Under a burst of several hundred simultaneous connections the listen backlog (`kern.ipc.somaxconn`, 128) refuses some; a real hook then drops the event after 20 ms. Real traffic is far sparser, but heavy hook chatter could lose informational events.
- [ ] [REVIEW NEEDED] The decision timeout is one value per bridge (`EventBridgeConfiguration.decisionTimeout`), not per request; the app sets it to 55 s, between the card's 50 s and the hook's 60 s (`ApprovalTiming`, `App/AgentServices.swift`).
- [ ] [REVIEW NEEDED] Between `bind` and `chmod` the socket has default permissions for an instant; its directory is 0700, which closes the window for other users.
- [ ] [REVIEW NEEDED] Not exercised: the hook's crash-signal handlers, a chained command that never exits, any real agent CLI. The peer check ran against a real process tree in the app (a stand-in script under the session's shell calling `kovan-hook`).

- [ ] [REVIEW NEEDED] "Allow for this session" is sent to Claude Code as a plain allow: the `updatedPermissions` shape of the `PermissionRequest` output was not confirmed verbatim in the documentation — verify with a recorded fixture.
- [ ] [REVIEW NEEDED] What Claude Code does when the `PermissionRequest` hook prints no decision is not stated in the documentation read; Kovan assumes the CLI shows its own prompt.
- [x] The status line's `rate_limits` are mapped to `accountUsageUpdated(AccountUsage)`; the inspector does not show them yet ([[app-map#Window Regions]]).
- [ ] [REVIEW NEEDED] An older CLI shows a warning for hook events it does not know (for example `StopFailure`); the adapter does not check the installed version before installing yet.

- [ ] [REVIEW NEEDED] Q1: Claude Code `PermissionRequest` decision output format and the default when a hook returns no decision — [[ROADMAP#^f0-agt-01]].
- [ ] [REVIEW NEEDED] Linking an existing Claude account was verified end to end with a stand-in CLI in a temporary home (`scripts/e2e-agent.sh`, scenario 6), not yet with a real account: that Claude Code keeps the default account's state in `~/.claude.json` and must not be given `CLAUDE_CONFIG_DIR` for it comes from how the CLI lays out its files here, not from its documentation; an installed status line that prints nothing outside Kovan may look different from having none.
- [ ] [REVIEW NEEDED] The Codex adapter is documentation-derived and has never met a real CLI: the `hooks.json` shape and the stdin field names come partly from summarised pages; whether `".*"` is the right catch-all matcher, how the trust review looks to the user, and whether a `PermissionRequest` hook that waits is acceptable to Codex are unverified. The catalog has one OpenAI model (`gpt-5`).
- [ ] [REVIEW NEEDED] Q2: answered from the documentation (2026-12-09): `/model [model]` in a running Codex session, `codex resume <id>`; to be confirmed with a real CLI — [[ROADMAP#^f0-agt-02]], [[sdd#10.4 Codex CLI adaptörü]].
- [ ] [REVIEW NEEDED] Q3 / Q4: answered from the documentation (2026-12-09): `GEMINI_CLI_HOME` relocates the user directory; `ToolPermission` is the only documented notification type. The Gemini CLI documentation says the CLI was replaced by Antigravity CLI on 2026-06-18 — the lead deferred Gemini / Antigravity to a later phase (2026-12-09; Claude Code and Codex are verified first) and the target CLI is chosen then; hooks there run with a sanitized environment, so whether `KOVAN_*` reaches a hook must be checked first — [[ROADMAP#^f0-agt-03]], [[sdd#10.5 Gemini CLI adaptörü]].
- [ ] [REVIEW NEEDED] `StopFailure` is in the Claude Code mapping table but not among the hook entries Kovan installs in [[sdd#10.3 Claude Code adaptörü]] — confirm the event and add it to the installed set if it exists.
- [ ] [REVIEW NEEDED] [[sdd#11.1 Tasarım ilkeleri]] asks for a statically linked single binary; on Apple platforms the Swift runtime ships with the OS and is not linked statically — clarify what "static" must mean and measure the < 5 ms start target in phase 0.
- [ ] [REVIEW NEEDED] The transcript line shapes (Claude Code 2.1.340 assistant lines, codex-cli 0.175.0 `turn_context` / `token_count`) are not a documented interface of either CLI and may change with a CLI release; checked against the CLIs' file layout, not yet against a recorded real session — [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]].
- [x] ~~Why the Claude status line fed nothing in the lead's real session was not investigated.~~ The Xcode build had no `kovan-hook` in `Contents/Helpers`, so no session got `KOVAN_HOOK` and every hook and the status line stayed silent — [[2026-12-09-fix-repo-xcode-embed-kovan-hook]].
- [x] ~~The status stayed "Starting" because Claude Code skipped Kovan's hooks~~ — wrong guess. The bridge log of a real Claude Code 2.1.340 session (12:31) shows `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PermissionRequest`, `Stop` and `StatusLine` arriving, nothing rejected; a real codex-cli 0.175.0 session (12:46) shows every installed event, nothing rejected. The badge followed both (lead). What kept it at "Starting" was the time before the first prompt: see the two items below — [[2026-12-09-docs-hook-log-findings]].
- [ ] [REVIEW NEEDED] Claude Code's `SessionStart` never reached Kovan, although it is installed and the session opened after the app started; the badge leaves `starting` through the activity heuristic or the first prompt. Find out why (the CLI may run `SessionStart` hooks asynchronously, before the hook's environment is set up, or not at all for this launch path) — [[2026-12-09-docs-hook-log-findings]].
- [x] Codex sends `SessionStart` only with the first prompt (9 ms before `UserPromptSubmit`), not when the TUI opens; until then the activity heuristic moves the tab to `idle` — [[2026-12-09-docs-hook-log-findings]].
- Diagnosing hook delivery: `/usr/bin/log show --last 10m --info --style compact --predicate 'subsystem == "app.kovan" AND category == "bridge" AND process == "Kovan"'` (the full path: zsh has a `log` builtin).
- [ ] [REVIEW NEEDED] Minimum supported CLI version per adapter is required by [[sdd#10.7 Uyumluluk matrisi ve sürüm yönetimi]] but no versions are given.
