---
title: Schema — Data Model Reference
type: map
project: core
domains: [window-layout, accounts, session-state, agent-adapters]
status: scaffolded
updated: 2026-12-10
source_commit: 5797d57
description: Implemented vs planned SQLite tables of kovan.sqlite — schema v1 has 6 planned tables, 0 implemented; column conventions, Swift ↔ column mapping and design mismatches to resolve.
aliases: [Şema, Veritabanı şeması, Veri modeli]
tags: [type/map, project/core]
related: ["[[sdd]]", "[[core-map]]", "[[methodology]]", "[[HOME]]"]
---
# Schema — Data Model Reference

> [!info] Bakım
> Updated after every change in
> `Packages/KovanPersistence/**/Migrations/**` or a `*Migration*.swift` file. Do not edit
> manually without running the workflow. Status: NOT SCAFFOLDED —
> implemented by [[ROADMAP#^f1-core-04]] (schema v1 migrations and repositories).

Design source of truth: [[sdd#8.2 Veritabanı şeması (v1)]] (changes go there first). Swift types: [[sdd#7.2 Swift tipleri]]. Database file: `~/Library/Application Support/Kovan/kovan.sqlite` (WAL) — [[sdd#8.1 Dosya yerleşimi]].

## Status by Domain

| Domain | Design section | Planned | Implemented | Pending |
|---|---|---|---|---|
| [[domain-window-layout]] | [[sdd#8.2 Veritabanı şeması (v1)]] | 3 | 3 | — |
| [[domain-accounts]] | [[sdd#8.2 Veritabanı şeması (v1)]] | 1 | 1 | — |
| [[domain-session-state]] | [[sdd#8.2 Veritabanı şeması (v1)]] | 1 | 1 | — |
| [[domain-agent-adapters]] | [[sdd#8.2 Veritabanı şeması (v1)]] | 1 | 1 | — |

## Implemented Tables

All six tables of schema v1 exist: migration `v1_initial_schema` in `Packages/KovanPersistence/Sources/KovanPersistence/Migrations/V1InitialSchema.swift` — the DDL of [[sdd#8.2 Veritabanı şeması (v1)]], with indexes `idx_session_group` and `idx_event_session_ts`. WAL and foreign keys are on. A test pins the exact column lists.

| Table | Repository | Swift type |
|---|---|---|
| `workspace` | `GRDBWorkspaceRepository` | `WorkspaceRecord` (+ `WindowFrame`) |
| `tab_group` | `GRDBWorkspaceRepository` | `TabGroup` |
| `pane_layout` | `GRDBWorkspaceRepository` | opaque JSON `Data` until `PaneNode` exists |
| `account_profile` | `GRDBAccountRepository` | `AccountProfile` |
| `session` | `GRDBSessionRepository`, `DebouncedSessionRepository` | `SessionMeta` (+ `ContextUsage` in four flat columns) |
| `agent_event` | `GRDBAgentEventLog` | `AgentEventRecord` |

The column details stay in the tables below.

## Planned Tables

Column reference from [[sdd#8.2 Veritabanı şeması (v1)]]; every table below is implemented (see above).

### Pencere ve sekme grupları — [[domain-window-layout]]

| Table | Design | Notes |
|---|---|---|
| `workspace` | [[sdd#8.2 Veritabanı şeması (v1)]] | `id` PK; `name`; `window_frame` (JSON `{x,y,w,h}`); `sidebar_width` REAL default 288; `inspector_open` default 1; `active_session_id` |
| `tab_group` | [[sdd#8.2 Veritabanı şeması (v1)]] | `id` PK; `workspace_id` → `workspace` (CASCADE); `name`; `root_dir`; `color_token`; `is_collapsed` default 0; `sort_index`. Swift: `TabGroup` |
| `pane_layout` | [[sdd#8.2 Veritabanı şeması (v1)]] | `workspace_id` PK → `workspace` (CASCADE); `tree_json` — the split tree, Swift `PaneNode` ([[sdd#15.4 Bölme (split) modeli]]) |

### Hesap ve model yönetimi — [[domain-accounts]]

| Table | Design | Notes |
|---|---|---|
| `account_profile` | [[sdd#8.2 Veritabanı şeması (v1)]] | `id` PK; `display_name`; `badge_letter`; `color_token`; `provider` (`anthropic\|openai\|google\|local\|custom`); `agent` (`claude-code\|codex\|gemini-cli\|generic`); `plan_label`; `config_dir`; `env_json` default `{}`; `secret_refs_json` default `{}` (Keychain references only); `default_model`; `sort_index`. Swift: `AccountProfile` |

### Oturum durumu ve bildirimler — [[domain-session-state]]

| Table | Design | Notes |
|---|---|---|
| `session` | [[sdd#8.2 Veritabanı şeması (v1)]] | `id` PK; `group_id` → `tab_group` (CASCADE); `title`, `title_user_set`; `cwd`; `git_branch`; `launch_cmd_json`; `agent`; `account_id` → `account_profile` (SET NULL); `model_id`, `model_display`; `agent_session_id`; `purpose`, `purpose_source`; `status`; `unread_done`; `ctx_used`, `ctx_window`, `ctx_percent`, `cost_usd`; `sort_index`; `created_at`, `last_activity_at`. Index `idx_session_group(group_id, sort_index)`. Swift: `SessionMeta` + flattened `ContextUsage` |

### Ajan entegrasyonu — [[domain-agent-adapters]]

| Table | Design | Notes |
|---|---|---|
| `agent_event` | [[sdd#8.2 Veritabanı şeması (v1)]] | `id` INTEGER AUTOINCREMENT; `session_id` → `session` (CASCADE); `ts`; `kind` (normalized event type); `tool_name`; `summary` (≤ 120 chars, scrubbed); `payload_json` (debug mode only). Index `idx_event_session_ts(session_id, ts)`. Retention: last 500 rows per session |

## Conventions Snapshot

All `[DESIGN — not yet enforced]`, from [[sdd#8.2 Veritabanı şeması (v1)]] unless another source is given.

- **Keys**: `TEXT` primary keys holding UUID strings (Swift typed IDs `WorkspaceID`, `GroupID`, `SessionID`, `AccountID`); only `agent_event.id` is `INTEGER PRIMARY KEY AUTOINCREMENT`.
- **Naming**: tables singular `snake_case`; columns `snake_case`; structured values in `*_json` `TEXT` columns.
- **Types**: timestamps `REAL`; booleans `INTEGER NOT NULL DEFAULT 0/1`; enums as `TEXT` raw values of the Swift enums (`AgentKind`, `ProviderKind`, `Purpose`, `PurposeSource`, `SessionStatus`).
- **Foreign keys**: `ON DELETE CASCADE` down the tree workspace → tab_group → session → agent_event; `session.account_id` is `ON DELETE SET NULL`.
- **Secrets**: never in the database — `account_profile.secret_refs_json` holds Keychain references ([[0004-keychain-secrets]]).
- **Retention**: `agent_event` keeps the last 500 rows per session (FIFO); `payload_json` is `NULL` unless debug mode is on, and debug mode ends itself after 24 h ([[sdd#18.3 Veri minimizasyonu]]).
- **Migrations**: versioned with GRDB `DatabaseMigrator`; every migration tested to be reversible.
- **Writes**: UI state changes batched behind a 250 ms debounce; `flush` on app quit.

## Known Issues / Gotchas

- [x] `account_profile.sort_index` ↔ `AccountProfile.sortIndex`: the property was added to the Swift type ([[0013-shared-types-and-reducer-input]]).
- [ ] [REVIEW NEEDED] The ER diagram in [[sdd#7.1 Varlık ilişkileri]] attaches `PANE_LAYOUT` to `SESSION`, while the table `pane_layout` is keyed by `workspace_id` — confirm the table definition is the intended one.
- [ ] [REVIEW NEEDED] `workspace` has a table but no Swift struct in [[sdd#7.2 Swift tipleri]] (only `WorkspaceID`); `PROVIDER` and `MODEL` appear in the ER diagram but are not tables (enum `ProviderKind`, bundled `models.json`). Record the decision in [[sdd]] when the domain types are implemented.
- [x] Migrations live in `KovanPersistence/Sources/KovanPersistence/Migrations/`; migration test suites carry `Migration` in their name, so `swift test --filter Migration` selects them.
- [ ] [REVIEW NEEDED] Stored representations chosen by the implementation: identifiers as `TEXT` UUID strings, dates as `REAL` seconds since 1970, paths as `URL.path`. Upserts use `ON CONFLICT DO UPDATE` (never `INSERT OR REPLACE`, which would cascade-delete a session's events).
- [ ] [REVIEW NEEDED] Debug mode (payload storage) is held in memory only — the schema has no settings table — so a restart switches it off; it also ends 24 hours after it was enabled.
- [ ] [REVIEW NEEDED] `account_profile.agent` is documented as `claude-code|codex|gemini-cli|generic` but `AgentKind` also has `none`; there is no CHECK constraint.
