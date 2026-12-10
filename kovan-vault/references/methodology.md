---
title: Methodology — Coding Standards & Conventions
type: map
project: shared
domains: []
status: not-scaffolded
updated: 2026-12-10
source_commit: 5797d57
description: HOW Kovan is coded — principles, language rules, ADR status, data rules, per-sub-project standards, vault and git conventions, definition of done, testing and security rules, known gaps.
aliases: [Metodoloji, Kodlama standartları]
tags: [type/map, project/shared]
related: ["[[sdd]]", "[[project-overview]]", "[[HOME]]"]
---
# Methodology — Coding Standards & Conventions

> [!info] Bakım
> Updated only when a NEW pattern is introduced or an ADR
> changes status. HOW we code, not WHAT exists.

No code exists yet: every rule below is `[DESIGN — not yet enforced]` unless marked otherwise. This note is the shared summary of the working standards of each part, with sources.

## Core Philosophy

1. **Hooks first, screen scraping last.** Agent state comes from the CLIs' official hooks; terminal output is only a fallback signal — [[0005-hook-first-agent-integration]].
2. **Never slow or break the agent.** `kovan-hook` exits 0 within its time budget whatever happens — [[sdd#11.1 Tasarım ilkeleri]].
3. **One-way data flow.** UI reads `@Observable` stores and sends intents; side effects live in actors — [[0008-unidirectional-data-flow]].
4. **The engine is replaceable.** Nothing outside `KovanTerminal` knows the concrete terminal engine — [[0002-terminal-engine-abstraction]].
5. **Private by default.** No network calls (exceptions: the update check, and the remote explorer after consent — [[0016-remote-explorer-over-ssh]]), no stored prompts, secrets only in the Keychain — [[sdd#18. Güvenlik ve gizlilik]].
6. **Performance targets are requirements.** NFR-01…07 are measured and gated, not aspirations — [[sdd#4.2 Fonksiyonel olmayan gereksinimler]].

## Language Rules

- Conversation with the lead: Turkish. Code, identifiers, code comments, commit scopes: English.
- UI strings: Turkish and English through the String Catalog (NFR-12).
- Vault: HOME, hubs, overview, roadmap, ADRs, worklog in Turkish; reference maps in English with Turkish domain terms as the design uses them.
- Commit summaries: Turkish, Conventional Commits.

## Architecture Decisions

ADR notes live in `adr/` (`NNNN-slug.md`). Read the ADR before changing anything it covers; a changed decision gets a new ADR that supersedes the old one.

| ADR | Decision | Status |
|---|---|---|
| [[0001-swift6-swiftui-appkit-hybrid]] | Swift 6 + SwiftUI / AppKit hybrid | accepted |
| [[0002-terminal-engine-abstraction]] | `TerminalEngine` abstraction; SwiftTerm for the MVP, libghostty if the targets are missed | accepted — verified by the spike on an M4 Pro ([[ROADMAP#^f0-term-01]]); base M2 check open |
| [[0003-sqlite-grdb-persistence]] | Persistence: SQLite through GRDB.swift | accepted |
| [[0004-keychain-secrets]] | Secrets in the macOS Keychain | accepted |
| [[0005-hook-first-agent-integration]] | Agent integration: hooks first | accepted |
| [[0006-unix-socket-jsonl-ipc]] | IPC: Unix domain socket + JSON Lines | accepted |
| [[0007-developer-id-distribution]] | Distribution: Developer ID + notarization, outside the App Store | accepted |
| [[0008-unidirectional-data-flow]] | One-way data flow + `@Observable` stores | accepted |
| [[0009-stores-in-kovanui]] | Stores, `SessionRuntime` and application services live in `KovanUI`; infrastructure through protocols, injected by `App/` | accepted |
| [[0010-swift-testing-unit-tests]] | Unit, contract and integration tests in Swift Testing; XCUITest and `XCTMetric` stay on XCTest | accepted |
| [[0011-docs-in-vault]] | Documentation lives in `kovan-vault/`, not in `Docs/` | accepted |
| [[0012-engine-provides-surface]] | The engine provides the terminal surface, renderer and keyboard handling; batched PTY reads; immediate frame on interactive echo | accepted |
| [[0013-shared-types-and-reducer-input]] | Shared types live in `KovanCore`; `reduce` takes a `SessionInput` and a `ReduceContext`; the transition table is total | accepted |
| [[0014-swiftpm-app-build]] | Unattended builds use the root SwiftPM package; the Xcode project is for the IDE, signing and distribution | accepted |
| [[0015-side-assistant-headless-cli]] | The composer is gone; a side assistant in the inspector runs the account's CLI in its headless, read-only mode — a conversation of its own | accepted |
| [[0020-sparkle-updates]] | Sparkle 2.10.1 (MIT, first binary dependency) for updates: appcast on GitHub Pages, stable and beta channels, EdDSA signatures enforced by `scripts/appcast.sh`; the updater starts only in a bundled, non-demo, configured build; automatic checks after Sparkle's permission question | accepted |
| [[0021-monaco-editor-tab]] | File editor tab: vendored Monaco 0.58.0 (MIT) in one `WKWebView` per window, served only from `kovan-editor://` with a CSP and a non-persistent data store; editors are not sessions and live in memory; safe-save with a stamp check (`TextFileStoring` port in `KovanCore`, `LocalTextFileStore` in `KovanTerminal`); refreshed only by `scripts/update-monaco.sh`; Markdown preview with markdown-it + DOMPurify, local images only from open Markdown folders, web links opened only on a click | accepted |
| [[0019-release-from-swiftpm-build]] | The distributed app is the SwiftPM build that passed the tests: `scripts/release.sh` signs it with Developer ID inside out, notarizes and staples the app and the DMG; `--dry-run` runs the chain without credentials; the Xcode project stays for development | accepted |
| [[0018-public-repository-export]] | The public repository is a deterministic filtered export: the lead's identity and sign-off on every commit, contribution lines dropped, private working files and work logs left out; audited before every push | accepted |
| [[0017-apache-license-dco]] | The repository is Apache-2.0; contributions under DCO 1.1, no CLA; root `LICENSE` + `NOTICE`, third-party licences in the app bundle; name and logo not licensed; new dependencies must carry an Apache-compatible licence | accepted |
| [[0016-remote-explorer-over-ssh]] | The inspector has two tabs; its file explorer follows the terminal's directory and, inside `ssh`, lists the remote one after the user's consent through short read-only `BatchMode` ssh runs — the second exception to "no network calls"; a remote OSC 7 never becomes the local directory; a user switch inside ssh (prompt title) is listed as that user only after a second consent, through passwordless `sudo -n` or that user's own login, never with a password | accepted |

ADR-0001…0008 were decided in [[sdd#6. Teknoloji seçimleri ve mimari kararlar (ADR)]] and moved to notes on 2026-12-08. Candidates (open): see [[project-overview#Açık kararlar (ADR adayları)]].

## Data Rules

- Schema changes are written in [[sdd#8.2 Veritabanı şeması (v1)]] first, then a migration, then [[schema]].
- Typed identifiers (`SessionID`, `GroupID`, `AccountID`, `WorkspaceID`) — never a bare `UUID` or `String` for identity — [[sdd#7.2 Swift tipleri]].
- Enum raw values (`claude-code`, `gemini-cli`, `awaitingApproval`, …) are stored and configured values; renaming one is a schema change.
- Prompt text and tool inputs are processed in memory only; `agent_event.summary` ≤ 120 characters and scrubbed — [[sdd#18.3 Veri minimizasyonu]].
- Column and retention conventions: [[schema#Conventions Snapshot]].

## App & UI Standards (SwiftUI + AppKit)

Inventory: [[app-map]].

- SwiftUI for chrome, sidebar rows, inspector, palette, settings; AppKit for the terminal surface, focus, `NSOutlineView` and `NSSplitViewController` — [[sdd#15.1 Pencere yapısı (tasarımla eşleme)]].
- Stores are `@MainActor @Observable`, state `private(set)`; views send intents, never call actors or repositories.
- The UI names protocols only (`TerminalEngine`, adapter capabilities) — never a concrete engine or adapter.
- Model, account, purpose and status come from the same store values in all five places they are shown — [[sdd#Ek A — Normalize olay → UI etkisi]].
- Colours only through design tokens; visual values from the mockups in [[ui-design]] — [[sdd#Ek C — Tasarım token'ları (koyu tema)]].
- Every string from the String Catalog (tr + en); VoiceOver labels on sidebar rows; contrast ≥ 4.5:1 (NFR-11).
- Invisible sessions do not draw; emulation continues — [[sdd#15.3 Terminal yüzeyi]].

## Core Standards (Domain, Persistence, Security)

Inventory: [[core-map]], [[schema]].

- `KovanCore` imports Foundation only and also builds on Linux — [[sdd#20.2 Bağımlılık kuralları]].
- `SessionStateMachine.reduce` is a pure function returning the new status and side-effect values — [[sdd#12.2 Kurallar]].
- Signal priority: hook > OSC > heuristic; heuristics off for 30 s after a hook event.
- The purpose classifier is rule-based, local and deterministic, with hysteresis (`decay` 0.85, `margin` 1.5, `minEvents` 2) — [[sdd#13.3 Karar algoritması (histerezisli)]].
- Migrations through `DatabaseMigrator`, each reversible and tested; writes debounced 250 ms.
- The Keychain wrapper is the only caller of `SecItem*`; log masking for `sk-…` and `AIza…` patterns.

## Terminal Standards (Engine, PTY, Shell Integration)

Inventory: [[terminal-map]].

- Engine-specific types stay inside their adapter; the `TerminalEngine` protocol is the package's contract.
- `PTYHost` is an actor; per-session IO queue; `userInteractive` QoS for the active session, `utility` in the background — [[sdd#9.1 PTY oluşturma]].
- Terminate with `SIGHUP → SIGTERM → SIGKILL`; no zombie processes.
- Secrets exist only in `SpawnSpec.environment` on the way to `execve` — [[sdd#9.2 Ortam değişkenleri (her oturuma enjekte edilir)]].
- Shell integration loads without editing the user's rc files — [[sdd#9.4 Shell entegrasyonu]].
- Agent output is untrusted input: OSC 52 asks by default, OSC 8 only allow-listed schemes.
- Hot paths are instrumented with `os_signpost` and measured before and after a change — [[sdd#17. Performans ve Apple Silicon optimizasyonu]].

## Agent Integration Standards (Adapters, IPC, kovan-hook)

Inventory: [[integration-map]].

- A new CLI is a new `AgentAdapter` and nothing else (NFR-14) — [[sdd#10.1 Adaptör sözleşmesi]].
- Tolerant decoding: every payload field optional, unknown fields ignored, no crash on missing fields — [[sdd#10.7 Uyumluluk matrisi ve sürüm yönetimi]].
- Hook installation is idempotent, atomic, backed up, shown as a diff and approved; user hooks are preserved.
- `kovan-hook`: 50 ms budget, 20 ms connect limit, exit 0 always, stdout only for decisions — [[sdd#11.1 Tasarım ilkeleri]].
- EventBridge validates session, token (constant time) and peer PID; decisions come only from the UI — [[sdd#11.4 Sunucu (EventBridge)]].
- IPC fields are only added as optional; an incompatible change bumps `v`.
- Never read CLI tokens, imitate OAuth or bypass a CLI's hook-trust check.

## Workspace, CI & Distribution Standards

Inventory: [[workspace-map]].

- Package edges are exactly those of [[sdd#20.2 Bağımlılık kuralları]]; a new edge or third-party dependency needs an ADR, which names its licence: compatible with Apache-2.0 (MIT, BSD, Apache-2.0, ISC, Zlib; OFL / CC-BY for fonts and images) — never GPL, LGPL (static), AGPL, SSPL or unlicensed assets — [[0017-apache-license-dco]].
- arm64 only, macOS 14+, Swift 6 strict concurrency, `-O` + WMO + LTO — [[sdd#17. Performans ve Apple Silicon optimizasyonu]].
- SwiftLint + swift-format with repository configuration, required on pull requests — [[sdd#20.4 Kodlama standartları]].
- Signing, notarization, DMG and appcast run in CI on the release branch only — [[sdd#22. Derleme, dağıtım ve güncelleme]].
- No analytics or telemetry SDKs; the update check is the only network call Kovan makes by itself (the remote explorer connects only after the user's consent, [[0016-remote-explorer-over-ssh]]).
- Documentation lives in this vault, not in a `Docs/` folder — [[0011-docs-in-vault]].

## Obsidian Vault Conventions

- Every note has frontmatter: `type`, `project`, `domains`, `status`, `updated`, `description`, `aliases`, `tags`, `related`.
- Link with wikilinks (`[[note]]`, `[[note#Heading]]`, `[[note#^block-id]]`); code paths outside the vault stay inline code.
- Basenames are unique, kebab-case, English; Turkish names go to `aliases`.
- Map section headings, `### {table_name}` in [[schema]] and roadmap block IDs are stable anchors — do not rename.
- No orphans; review items are `- [ ] [REVIEW NEEDED] …`; warnings are `> [!warning]` callouts.
- Read sections with the vault helper, never `sdd.md` whole.

## Git Conventions

- Branches: `{type}/{scope}/{description}` from up-to-date local `main` (`feat/terminal/pty-host`).
- Scopes: sub-project keys (`app`, `core`, `terminal`, `integration`, `workspace`), domain keys, or `ci` / `docs` / `repo` / `perf` / `a11y`.
- Conventional Commits with Turkish summaries: `feat(session-state): durum makinesi geçiş tablosu ve bildirim yan etkileri`.
- Code and the vault notes of the same task are committed together; squash merge into local `main`; the branch is deleted after its tree is proven identical.
- `git push` and `git branch -D` always ask first.
- Commits carry the lead's identity ("Ulaşcan Ertürk", repository-local git config) and a DCO `Signed-off-by` (`git commit -s`); a change written with help is signed off by the human who submits it — [[0017-apache-license-dco]].
- The public repository is a filtered export, never a direct push: `scripts/export-public.py`, then `scripts/audit-history.py --public` with no findings — [[0018-public-repository-export]], [[public-export]]. `main` is never rewritten once exported.

## Definition of Done

- Quality gate passed (`scripts/gate.sh`).
- Vault current and `scripts/vault.py check` clean: maps, hubs, roadmap row, worklog.
- Differences from [[sdd]] or an ADR recorded in the same change.
- Commit and merge to `main` approved by the lead.

## Testing Conventions

From [[sdd#21. Test stratejisi]] and [[0010-swift-testing-unit-tests]]:

- Framework: Swift Testing (`@Suite`, `@Test`, `#expect`) for unit, contract and integration tests in every SwiftPM package; XCTest only for XCUITest flows and `XCTMetric` performance tests. Table- and fixture-driven tests are parameterized (`@Test(arguments:)`); tests that share an external resource (test keychain, socket, PTY) are `.serialized`.
- Table-driven tests for every `reduce` transition; TR / EN prompt cases and hysteresis for the classifier.
- Golden tests (bytes → grid snapshot), `vttest` / `esctest`, Unicode cases for the terminal engine.
- Adapter contract tests over recorded fixtures in `Tests/Fixtures/hooks/<agent>/<cli-version>/`.
- Hook installation against empty, user-hooked and corrupt configuration — always in temporary directories.
- EventBridge: invalid token, foreign PID, overflow, 50 concurrent sessions.
- XCUITest critical flows with a fake adapter; snapshot tests for dark / light.
- `XCTMetric` performance tests with p50 / p95 thresholds as a CI regression gate.
- Work that finishes on its own time (a timer, a debounce, an observation update, a lazily started process) is awaited with `eventually { … }` (KovanUI and KovanIPC test support), never a fixed `Task.sleep`: a fixed wait fails on a loaded CI runner. A fixed wait stays only where the test proves that something does *not* happen — [[2026-12-10-test-app-kosul-tabanli-bekleme]].
- Tests never depend on the machine's state: no real `UserDefaults` suite (it leaves a plist in `~/Library/Preferences` even after `removePersistentDomain`; use an in-memory store), no real install path such as `/Applications/Kovan.app` (use a path that never exists).
- Made-up credentials in tests are assembled at run time (`"AIza" + "…"`, `"sk-" + "…"`) and follow an obviously synthetic pattern, so that secret scanners do not report the public repository.

## Security Rules

All `[DESIGN — not yet enforced]`, from [[sdd#18.2 Tehdit modeli (özet)]]:

- Socket mode 0600, per-session token, `LOCAL_PEERPID` process-tree validation.
- A socket client can request a decision, never supply one.
- API keys: Keychain → child environment only; masked in logs; absent from crash reports and diagnostics.
- Hook installation: atomic write, backup, diff, one-click removal.
- OSC 52 clipboard write asks by default; OSC 8 links need ⌘+click and an allow-listed scheme.
- `EnableSecureEventInput` on password prompts; secure input never enters composer history.
- Development and tests never touch the real `~/.claude`, `~/.codex`, `~/.gemini`, `~/.kovan`, the login Keychain or `~/Library/Application Support/Kovan`.

## Known Gaps / Review Needed

- [x] Unit test framework: Swift Testing — [[0010-swift-testing-unit-tests]].
- [x] The package that holds the stores and application services: `KovanUI` — [[0009-stores-in-kovanui]].
- [x] SwiftLint and swift-format rule sets exist — [[workspace-map#Root Configuration]].
- [x] ADR notes exist for ADR-0001…0008 — [[ROADMAP#^f0-ops-03]].
- [ ] [REVIEW NEEDED] Performance gate commands and reference-machine procedure are not defined until `Tests/Perf/` exists.
- [ ] [REVIEW NEEDED] Standards above are taken from the design; re-check each against real code after the phase 1 scaffolding and mark what is enforced.
