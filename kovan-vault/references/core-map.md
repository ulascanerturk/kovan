---
title: Core Map — KovanCore, KovanPersistence, KovanSecurity
type: map
project: core
domains: [session-state, purpose, accounts, security, window-layout, settings]
status: scaffolded
updated: 2026-12-10
source_commit: 320ce47
description: Inventory of the UI-free packages — domain types, AgentEvent / TerminalSignal cases, state machine transitions, purpose classifier signals, repositories, Keychain and masking. Not scaffolded; all entries planned from the SDD.
aliases: [Çekirdek haritası, Alan modeli haritası]
tags: [type/map, project/core]
related: ["[[methodology]]", "[[schema]]", "[[HOME]]"]
---
# Core Map — KovanCore, KovanPersistence, KovanSecurity (`Packages/`)

> [!info] Bakım
> Updated after every change in `Packages/KovanCore/**`,
> `Packages/KovanPersistence/**` or `Packages/KovanSecurity/**`. Do not edit manually without
> running the workflow. Status: IMPLEMENTED — domain model, events, state machine, classifier, ports; SQLite persistence; Keychain store and log masking.

Standards: [[methodology#Core Standards (Domain, Persistence, Security)]]. Tables: [[schema]].

## Stack

| Component | Planned (source/ADR) | Installed (Package.swift) |
|---|---|---|
| Language | Swift 6, strict concurrency — [[sdd#20.4 Kodlama standartları]] | — |
| `KovanCore` | Foundation only, builds on Linux — [[sdd#20.2 Bağımlılık kuralları]] | — |
| Persistence | SQLite, GRDB.swift, WAL, `DatabaseMigrator` — [[0003-sqlite-grdb-persistence]] | — |
| Secrets | macOS Keychain, service `app.kovan.account` — [[0004-keychain-secrets]] | — |
| Logging | `Logger(subsystem: "app.kovan")` — [[sdd#23. Gözlemlenebilirlik]] | — |
| Tests | table-driven unit tests — [[sdd#21.1 Birim testleri]]; framework *(proposed)* | — |

## Package Layout

```
Packages/KovanCore/                 no dependencies; Foundation only
└── Sources/KovanCore/
    ├── Model/         Identifiers, Enums, TabGroup, AccountProfile, SessionMeta (+ ContextUsage), SharedTypes
    ├── Events/        AgentEvent
    ├── StateMachine/  SessionState (SessionInput, SessionState, ReduceContext), SideEffect, SessionStateMachine (+Effects)
    ├── Purpose/       TextNormalizer, PurposeSignals (+ PurposeWeights), PurposeClassifier
    ├── Terminal/      TerminalSize, TerminalSignal, ProgressState, SpawnSpec, ProcessInfoSnapshot, SSHTarget (+ SSHCommandLine),
                       RemotePrompt (+ RemotePromptIdentity)
    ├── Explorer/      ExplorerTypes: ExplorerLocation, ExplorerEntry(Kind), ExplorerListing, ExplorerError, ExplorerPath,
                       DirectoryListing (port)
    └── Ports/         WorkspaceRepository (+ WorkspaceRecord, WindowFrame), SessionRepository, AccountRepository,
                       AgentEventLog (+ AgentEventRecord, AgentEventRetention), SecretStore,
                       TextFileStoring (+ TextFileStamp, TextFileContents, TextFileError, TextFileLimits — editor tab, ADR-0021)
Packages/KovanPersistence/          KovanCore + GRDB.swift 7.12.1 (exact)
└── Sources/KovanPersistence/
    ├── KovanDatabase.swift, PersistenceError.swift
    ├── Migrations/    Migration, V1InitialSchema
    └── Repositories/  GRDBWorkspaceRepository, GRDBSessionRepository, DebouncedSessionRepository,
                       GRDBAccountRepository, GRDBAgentEventLog, SessionRow, RowCoding
Packages/KovanSecurity/             KovanCore only
└── Sources/KovanSecurity/
    ├── Keychain/      KeychainSecretStore, KeychainBackend, SystemKeychainBackend
    ├── InMemorySecretStore.swift, LogMasker.swift, SecurityError.swift
```

Tests (Swift Testing): `KovanCoreTests` — ssh command line parsing and explorer types (`SSHCommandLineTests`), model round trips, the full transition table (status × input), priority windows, unread handling, the notification matrix, classifier samples (TR / EN), hysteresis.

## Domain Types

`Model/` — as in [[sdd#7.2 Swift tipleri]] plus the helper types of [[0013-shared-types-and-reducer-input]]. All `Sendable`; persisted types `Codable`.

| Type | Kind | Notes | Domain |
|---|---|---|---|
| `WorkspaceID`, `GroupID`, `SessionID`, `AccountID` | structs over `UUID` | encode as a bare UUID string | — |
| `TabGroup` | struct | `name`, `rootDirectory`, `colorToken`, `isCollapsed`, `sortIndex` | [[domain-window-layout]] |
| `AccountProfile` | struct | `badgeLetter` is a one-grapheme `String` (`Character` is not `Codable`); has `sortIndex`; `secretRefs: [String: KeychainRef]` — never a secret value. `validationIssues(among:)` enforces a non-empty name and a badge letter used once (Turkish casing); `suggestedBadgeLetter(for:)` | [[domain-accounts]] |
| `SessionMeta`, `ContextUsage` | structs | persisted session metadata | [[domain-session-state]] |
| `ProviderKind`, `AgentKind`, `Purpose`, `PurposeSource`, `SessionStatus` | enums | raw values as in the design (`claude-code`, `gemini-cli`, …) | — |
| `ModelRef`, `KeychainRef`, `ApprovalRequest`, `ApprovalDecision`, `ToolInputSummary`, `StartSource`, `RawHookEvent` | structs / enums | `ApprovalRequest.id` is the IPC request id; `ToolInputSummary` carries only a command prefix and a file extension | [[domain-agent-adapters]] · [[domain-approval]] |
| `SSHTarget`, `SSHCommandLine` | struct / enum (`Terminal/SSHTarget.swift`) | the destination and the repeatable connection options of an interactive `ssh` command line (OpenSSH grammar: clusters, attached values, `--`); forwarding, logging and escape options and `-o` keys that forward, run commands or change multiplexing / batch mode are dropped; `-N -W -O -Q -G -V` yield nil. Memory only, never stored. `replacingUser(_:)` (another user: `user@` replaced, `-l` dropped, `ssh://` kept), `isValidUserName(_:)` (`[A-Za-z0-9_.-]`, no leading `-`, ≤ 64) — [[0016-remote-explorer-over-ssh]] | [[domain-terminal-core]] |
| `RemotePrompt`, `RemotePromptIdentity` | enum / struct (`Terminal/RemotePrompt.swift`) | reads Debian / RHEL prompt titles (`[(chroot)]user@host: dir`, `user@host:dir`) into user, host and directory (`~` → `~user`); anything else is nil | [[domain-terminal-core]] |
| `ExplorerLocation`, `ExplorerEntry`, `ExplorerListing`, `ExplorerError`, `ExplorerPath`, `DirectoryListing` | enums / structs / port (`Explorer/ExplorerTypes.swift`) | the explorer of the inspector: `.local(path:)` / `.remote(SSHTarget, path:, access:)` (nil = listing user's home; `~user/…` allowed), `RemoteAccess` (`.login`, `.sudo(user:)`, `.direct(user:)`), `ExplorerListing.user` (who listed), `ExplorerError.elevationFailed`, `ExplorerPath.parent`, entries in explorer order (directories first, Finder order), POSIX path helpers and shell quoting; runtime only. `KovanTerminal` implements the port | [[domain-window-layout]] |
| `SessionRuntime` | `@MainActor @Observable` class, not persisted; declared in `KovanUI`, not in `KovanCore` ([[0009-stores-in-kovanui]]) | [PLANNED] | [[domain-session-state]] |

## Events & Signals

- `Events/AgentEvent.swift` — the fourteen cases of [[sdd#10.2 Normalize edilmiş olay modeli]]: `sessionStarted`, `sessionEnded`, `promptSubmitted`, `toolWillRun`, `toolDidRun`, `approvalRequested`, `awaitingInput`, `turnCompleted`, `turnFailed`, `contextUpdated`, `modelChanged`, `notification`, `compacting`, `accountUsageUpdated` (`AccountUsage` / `UsageWindow` in `Model/AccountUsage.swift`; never changes status).
- `Terminal/TerminalSignal.swift` — thirteen cases (title, working directory, remote working directory — OSC 7 naming another host, never written to the local directory ([[0016-remote-explorer-over-ssh]]), OSC 133 A / B / C / D, notification, progress, bell, hyperlink, clipboard write, alternate screen — the last one is inert in the reducer); emitted by the engine adapter — [[terminal-map#Terminal Signals]].
- Prompt text travels in `promptSubmitted(text:)` for classification only; nothing in `KovanCore` stores it.

## State Machine

`SessionStateMachine.reduce(_ state: SessionState, _ input: SessionInput, _ context: ReduceContext) -> (SessionState, [SideEffect])` — pure, total, no clock ([[0013-shared-types-and-reducer-input]]).

| Input | Effect on status |
|---|---|
| `.agent(event)` (hook) | records `lastHookEventAt` unless the event is informational (`AgentEvent.isInformational`: `contextUpdated`, `modelChanged`, `accountUsageUpdated` — the status line's data, which would otherwise keep the heuristics silent for good). `sessionStarted`: starting → idle. From every live status: `sessionEnded` → idle, `promptSubmitted` → running, `approvalRequested` → awaitingApproval, `turnCompleted` → completed, `turnFailed` → failed. `toolDidRun`: awaitingApproval → running. `awaitingInput`: running → awaitingInput. Other events never change status |
| `.terminal(signal)` (OSC) | ignored for 30 s after a hook event. `promptStart`: starting → idle. `commandExecuted`: starting / idle / completed / failed → running. `commandFinished`: running → completed (exit 0 or unknown) or failed |
| `.inferred(event)` | as `.agent`, but ignored for 30 s after a hook event or an OSC transition |
| `.approvalResolved(decision)` | awaitingApproval → running, for all three decisions |
| `.viewed` | clears the unread mark; completed → idle; re-shows the card of a pending approval |
| `.processExited` | every live status → exited; `exited` absorbs every input |

- `AgentActivityInference` (`StateMachine/AgentActivityInference.swift`, [[sdd#12.2 Kurallar]]): pure, clock from the caller, timestamps only. `noteOutput(at:)` / `noteInput(at:)`; `evaluate(status:now:)` → output in each of the last three 0.5 s slices, not counting the echo of typing (output ≤ 0.25 s after input, slices with input) → `promptSubmitted` (from starting / idle / completed / failed / awaitingInput); `running` and 3 s without output → `turnCompleted`; `starting` and 3 s quiet after the first output → `sessionStarted`; never from awaitingApproval. The store feeds the result as `.inferred` — [[2026-12-09-fix-session-state-agent-status-badge]].
- `SessionState`: `status`, `hasUnreadCompletion`, `lastHookEventAt`, `lastTerminalSignalAt`, `turnStartedAt`, `pendingApproval`; `SessionState.restored(hasUnreadCompletion:)` is the `exited` state a relaunch loads.
- `ReduceContext`: `now`, `isSessionVisible`, `isAppActive`, `completionNotificationThreshold` (default 30 s).
- `SideEffect` — the cells of [[sdd#12.3 Bildirim politikası]]: `showApprovalCard` / `dismissApprovalCard`, `setSidebarBadge` / `clearSidebarBadge`, `playApprovalSound`, `postSystemNotification(kind)`, `setDockBadge(raised:)`, `setUnreadMark`, `showInlineFailure`. Effects are emitted only when the status changes (a repeated `approvalRequested` re-shows its card). An app in the background takes the third column whatever the session's visibility.

## Purpose Classifier

`Purpose/PurposeClassifier.swift` — a value type holding scores and counters only ([[sdd#13. Amaç sınıflandırıcı ve sekme ikonu]]).

| Item | Value |
|---|---|
| Inputs | `ingest(_ event: AgentEvent)` (`promptSubmitted`, `toolWillRun`), `ingest(launchCommand:)`, `ingest(gitBranch:)`, `agentChanged(to:)` |
| Hysteresis | `decay` 0.85 per new prompt, `margin` 1.5, `minEvents` 2 between changes; the first decision of a session is exempt from `minEvents` |
| Weights (`PurposeWeights`) | keyword 3.0 · command pattern 2.0 · written `.md` / test file 1.5 · write tool 1.0 → `code` · read-only tool 1.0 → `research` (first five tool calls, before any write) · branch prefix 1.0 |
| Start | `code` with an agent, `shell` without; a plain shell is never reclassified |
| Manual | `choose(_:)` sets `PurposeSource.manual` and stops automatic changes; `returnToAutomatic()` re-evaluates the kept scores at once |
| Text | `TextNormalizer` folds case with Turkish rules (`İ/i`, `I/ı`) and strips diacritics; keywords match at word starts in Turkish and English |

Launch-command and branch signals add scores but do not count as events. Ties break by `Purpose` declaration order with the current class winning, so results never depend on dictionary order.

## Repositories

Ports in `KovanCore/Ports/` (what `KovanUI` depends on — [[0009-stores-in-kovanui]]); implementations in `KovanPersistence`.

| Port | Methods | Implementation |
|---|---|---|
| `WorkspaceRepository` | `loadDefaultWorkspace`, `saveWorkspace`, `loadGroups(in:)`, `saveGroup(_:in:)`, `deleteGroup`, `reorderGroups(_:in:)`, `loadPaneLayout(for:)`, `savePaneLayout(_:for:)` | `GRDBWorkspaceRepository` — creates a workspace named "Default" when none exists |
| `SessionRepository` | `loadSessions`, `upsert`, `delete`, `reorder(_:in:)`, `move(_:to:at:)`, `flush` | `GRDBSessionRepository` (immediate); `DebouncedSessionRepository` (actor) coalesces updates of a session in a 250 ms window that opens at the first pending change and is not extended; reads, reorder and move flush first |
| `AccountRepository` | `loadAccounts`, `upsert`, `delete` | `GRDBAccountRepository` — non-secret fields only |
| `AgentEventLog` | `append`, `recent(for:limit:)`, `prune(session:)`, `setDebugMode(enabled:now:)` | `GRDBAgentEventLog(database:sanitizer:retentionLimit:)` — the summary is masked by the injected sanitizer, then cut to 120 characters; 500 events per session, pruned in the append transaction |

- `KovanDatabase(fileURL:)` / `KovanDatabase.inMemory()` — the app decides the path; nothing in the package names a user directory.
- GRDB has no down migrations: each `Migration` carries `up` and `down`, and a test applies `down` and migrates again.
- All in all `async throws`; raw GRDB errors (for example a foreign-key violation) pass through unwrapped.

## Security

| Type | Notes |
|---|---|
| `SecretStore` (port, `KovanCore`) | `read(_:)`, `write(_:for:)`, `delete(_:)` keyed by `KeychainRef`; values never appear in errors or descriptions |
| `KeychainSecretStore` | `kSecClassGenericPassword`, default service `app.kovan.account`; `reference(for: AccountID)`; refuses an empty secret; built on a `KeychainBackend` (`SystemKeychainBackend` in the app) |
| `InMemorySecretStore` | for tests and previews of other packages |
| `LogMasker.mask(_:)` | rule table: `*_API_KEY` / `*_TOKEN` / `*_SECRET` / `*_PASSWORD` assignments, JSON keys of the same kind, `Authorization: Bearer …`, bare `Bearer …`, `sk-…` (20+ characters, not inside a word), `AIza…`; idempotent |

Tests never touch the login keychain: real-Keychain round trips run against a temporary file keychain created for the test (skipped if one cannot be created); the store logic is also tested against a fake backend.

## Error Types

| Error | Package | Notes |
|---|---|---|
| `PersistenceError` | `KovanPersistence` | `LocalizedError`; GRDB's own errors are not wrapped |
| `SecurityError` | `KovanSecurity` | `LocalizedError`; never carries a secret value |
| `PTYError` | `KovanTerminal` | see [[terminal-map#PTY & Process]] |

`[PLANNED]`: user-facing texts from the String Catalog — [[sdd#20.4 Kodlama standartları]].

## Quality Gate

Defaults until the sub-project is scaffolded:

```bash
swift format lint --strict --recursive Packages/KovanCore Packages/KovanPersistence Packages/KovanSecurity
swiftlint lint --strict Packages/KovanCore Packages/KovanPersistence Packages/KovanSecurity
swift test --package-path Packages/KovanCore
swift test --package-path Packages/KovanPersistence
swift test --package-path Packages/KovanSecurity
! grep -rnE "^import (AppKit|SwiftUI|Cocoa|UIKit|Metal|MetalKit)" Packages/KovanCore/Sources
# ONLY if the change set contains a migration (test-name filter is *(proposed)*):
swift test --package-path Packages/KovanPersistence --filter Migration
```

## Known Issues / Gotchas

- [x] `reduce` takes a `SessionInput` and reads time and visibility from a `ReduceContext` — [[0013-shared-types-and-reducer-input]].
- [x] `SessionRuntime` is `@MainActor @Observable` and holds `TerminalEngine` and `PTYHandle`; it cannot live in the UI-free `KovanCore` — decided: it lives in `KovanUI` with the stores ([[0009-stores-in-kovanui]]).
- [x] `TerminalSignal`, `SpawnSpec`, `ProcessInfoSnapshot` and `TerminalSize` are declared in `KovanCore` (`Sources/KovanCore/Terminal/`) — [[0013-shared-types-and-reducer-input]].
- [x] Helper types used in signatures (`ModelRef`, `KeychainRef`, `ApprovalRequest`, `ToolInputSummary`, …) are defined by [[0013-shared-types-and-reducer-input]].
- [x] A restored session loads as `exited`; shells respawn when visible, agent tabs wait behind a restore placeholder — [[0013-shared-types-and-reducer-input]].
- [ ] [REVIEW NEEDED] Schema ↔ Swift mismatches listed in [[schema#Known Issues / Gotchas]] (`sort_index` is closed).
- [ ] [REVIEW NEEDED] Classifier: with decay 0.85 and keyword weight 3.0, strictly alternating two purposes for many prompts converges to a lead of about 1.6 — just above the margin — so the icon can flip on every prompt after a long alternation. Raise `margin` to about 1.7 or change the decay if that shows in practice ([[sdd#13.3 Karar algoritması (histerezisli)]]).
- [ ] [REVIEW NEEDED] `ToolInputSummary` has no path, so the `docs/` and `tests/` directory rules of the design are approximated by file extension.
- [ ] [REVIEW NEEDED] A Linux build of `KovanCore` has not been run (sources import Foundation only).
- [ ] [REVIEW NEEDED] The pane tree crosses the port as opaque JSON; type it once `PaneNode` ([[sdd#15.4 Bölme (split) modeli]]) exists — no migration needed.
- [x] The stores in `KovanUI` write through the repositories and restore on launch — [[app-map#Stores & Services]].
