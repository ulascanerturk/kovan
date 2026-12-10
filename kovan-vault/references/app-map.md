---
title: App Map — app target and KovanUI
type: map
project: app
domains: [window-layout, palette, approval, settings, purpose, accounts, session-state, terminal-core]
status: scaffolded
updated: 2026-12-10
source_commit: 320ce47
description: Inventory of the macOS app target (App/) and KovanUI — window regions, stores and services, views, AppKit bridges, shortcuts, palette, design tokens, localisation, accessibility. Not scaffolded; all entries planned from the SDD.
aliases: [Uygulama haritası, UI haritası]
tags: [type/map, project/app]
related: ["[[methodology]]", "[[ui-design]]", "[[HOME]]"]
---
# App Map — app target and KovanUI (`App/`, `Packages/KovanUI/`)

> [!info] Bakım
> Updated after every change in `App/**`, `Packages/KovanUI/**`,
> `Resources/Fonts/**` or `Design/**`. Do not edit manually without running the workflow.
> Status: IMPLEMENTED in part — window, stores, title bar, sidebar, tab strip, pane header, terminal host, inspector and status bar exist; palette, approval card, composer, account screens, notifications and persistence wiring are planned.

Standards: [[methodology#App & UI Standards (SwiftUI + AppKit)]]. Visual source: [[ui-design]].

## Stack

| Component | Planned (source/ADR) | Installed (Package.swift / project) |
|---|---|---|
| Language | Swift 6, strict concurrency — [[0001-swift6-swiftui-appkit-hybrid]] | — |
| UI | SwiftUI (chrome, sidebar rows, inspector, palette, settings) + AppKit (terminal surface, focus, outline, split view) — ADR-001 | — |
| State | `@MainActor @Observable` stores, actor services — [[0008-unidirectional-data-flow]] | — |
| Rendering | `CAMetalLayer`, display-link sync — [[sdd#15.3 Terminal yüzeyi]] | — |
| Notifications | `UNUserNotificationCenter` — [[sdd#12.3 Bildirim politikası]] | — |
| Localisation | String Catalog, tr + en — NFR-12 | — |
| Fonts | Inter (UI), JetBrains Mono (terminal), OFL, `Resources/Fonts/` — [[sdd#Ek C — Tasarım token'ları (koyu tema)]] | — |
| Tests | swift-snapshot-testing, XCUITest — [[sdd#21.4 Entegrasyon ve UI testleri]]; unit tests in Swift Testing ([[0010-swift-testing-unit-tests]]) | — |
| Platform | macOS 14+, arm64 — NFR-13 | — |

## Project Structure

```
App/
├── Main.swift                  @main — AppKit life cycle, no storyboard
├── AppDelegate.swift           composition root: PTYHost, engine factory, shell spec, stores; menu commands; LaunchMode, DataLocation
├── AgentServices.swift         EventBridge + SessionRegistry + AdapterRegistry + AgentLauncher + ProfileDirectories; hook events → SessionStore
├── ProfileServices.swift       ProfileServicing over adapters, ProfileDirectories, the secret store and the catalog; VersionProbe (`<shell> -l -i -c "exec 'claude' --version"`, 10 s)
├── OverlayPresenter.swift      presents the launcher and the accounts screen as overlays inside the main window
├── DevelopmentScenario.swift   sessions an unbundled build opens by itself at launch (end-to-end checks, measurements)
├── SpawnTiming.swift           `spawn` signpost from the tab request to the running process; `KOVAN_TIMING=<file>` logs the durations
├── AssistantRunner.swift       AssistantServicing: one headless run of the account's CLI per message (HeadlessRun)
├── SystemNotifier.swift        SystemNotifying with UNUserNotificationCenter (bundled app only), Dock tile badge, NSSound
├── NotificationComposition.swift  builds NotificationService + SystemNotifier for a model
├── MainMenu.swift              menu bar built in code (Kovan, File, Edit, View, Window); AppCommands selectors; the update items target `UpdateController`
├── Updates.swift               UpdateConfiguration (SUFeedURL / SUPublicEDKey of the bundle), UpdatePreferences (`updates.betaChannel`), UpdateController (Sparkle's standard controller, started only when bundled, not demo and configured; menu validation; `allowedChannels`) — [[0020-sparkle-updates]]
├── MainWindowController.swift  NSWindow (full-size content, hidden title), traffic-light layout; MainViewController
├── WindowSnapshot.swift        captures the window to a PNG (KOVAN_SNAPSHOT) for comparison with the mockups
└── Kovan.entitlements
Packages/KovanUI/Sources/KovanUI/
├── Theme/      DesignTokens (KovanColor, KovanMetrics), KovanFont, KovanIcon + SVGPath, TerminalTheme, KovanStrings
├── Stores/     AppModel, WorkspaceStore + AccountStore, SessionStore (+Preview), SessionRuntime, SessionDependencies
├── Views/      TitlebarView, SidebarView, TabStripView, PaneHeaderView, TerminalHostView, ContentAreaView,
│               EditorPaneView (header, notice, failure), EditorHostView,
│               InspectorView (tabs), ExplorerView (+ elevation card), ExplorerTreeList (+ ExplorerRowView), StatusBarView, Components (AccountBadge, StatusDot, SectionLabel, GhostButtonStyle)
├── Accounts/   ProfileServicing (port), AgentLauncherModel / View, AccountsScreenModel / AccountsView, ProfileFormModel / View, HookDiff, OverlayComponents, OverlayKey (+ OverlayKeyMonitor), AppModel+Agents
├── Switching/  SwitchingChoices, SwitchingMenus
├── Assistant/  AssistantServicing (port), AssistantConversation, AppModel+Assistant
├── Editor/     EditorStore + EditorDocument (editor tabs, ADR-0021), EditorDisplaying (port to the page), EditorWebHost + EditorWebView (WKWebView, key policy), EditorSchemeHandler (`kovan-editor://`), EditorKeyPolicy, EditorTheme, AppModel+Editor (`TabRef`, `openInEditor`)
├── EditorWeb/  index.html, bridge.js, editor.css, monaco/ (vendored Monaco 0.58.0 `min/vs`; `.copy` resource, refreshed only by `scripts/update-monaco.sh`)
├── Explorer/   ExplorerTree (per-session tree state, ExplorerNode, ExplorerRow), AppModel+Explorer (show / hide, copy / insert path, Finder), ExplorerTree+Elevation (user switch: `RemoteGrant`, `ElevationState`), ExplorerTree+Selection (keyboard), SessionStore+Explorer (remote target, user and directory)
├── TerminalSettings/  TerminalSettingsModel, TerminalSettingsView
├── Notifications/  NotificationService (executes side effects), SystemNotifying (port), AttentionMark (derived row / tab / group mark)
├── Preview/    DemoWorkspace — the sessions of the main-window mockup, without child processes
├── Support/    Localization (Strings)
└── Resources/  Localizable.xcstrings (en, tr), Fonts/ (Inter and JetBrains Mono, four weights each, OFL licences)
AppTests/                              KovanAppTests — the app target's own logic: DataLocation, DevelopmentScenario, VersionProbe, SpawnTiming, Updates (`swift test` at the repository root)
Packages/KovanUI/Tests/KovanUITests/   Fakes (host, process, engine, surface, AgentRecorder), SessionStoreTests, AgentSessionTests, AppModelTests, …
```

Launch modes (environment): `KOVAN_DEMO=1` shows the demo workspace (`KOVAN_DEMO_ATTENTION=1` adds a collapsed group with a waiting and a failed session and focuses the session that awaits approval); `KOVAN_SNAPSHOT=<path>` renders in software (and keeps drawing on a locked screen), writes the window as a PNG after three seconds and exits; `KOVAN_OPEN_FIND=1` opens the terminal's find bar; `KOVAN_OPEN_TERMINAL_SETTINGS=1` the settings of the active terminal; `KOVAN_ASSISTANT_PROMPT=<message>[|…]` (unbundled builds) sends messages to the active session's assistant; `KOVAN_OPEN_LAUNCHER=1` opens the agent launcher and `KOVAN_OPEN_ACCOUNTS=<1|list|create|invalid|review|saved|remove|tested>` the accounts screen at that stage (for captures); `KOVAN_AUTOSTART_AGENT=<name>[,<name>…]` (unbundled builds only) creates the missing profiles and opens agent tabs (`KOVAN_AUTOSTART_KIND=<claude-code|codex>` chooses their agent), `KOVAN_AUTOSTART_GRID=<groups>x<tabs>` as a grid using the profiles in turn, `KOVAN_AUTOSTART_SHELLS=<n>` opens plain shell tabs, `KOVAN_AUTOSTART_LINK=<short code>[,…]` links existing Claude accounts of the given home and opens a tab with each (`App/DevelopmentScenario.swift`); `KOVAN_ACCOUNTS_HOME` (or a `HOME` that is not the real one) is where an unbundled build looks for existing accounts — never the real home (`DataLocation.accountsHome`); `KOVAN_TIMING=<file>` logs each tab's spawn time; `KOVAN_HOOK_PATH` names the `kovan-hook` binary when the app is not bundled; `KOVAN_DATA_DIR` / `KOVAN_PROFILES_DIR` override the data and profile directories. Reference capture: `_attachments/2026-12-09-ana-pencere-demo.png` (first version: `_attachments/2026-12-08-ana-pencere-demo.png`).

`Design/` holds the read-only mockups ([[ui-design]]).

## Window Regions

From [[sdd#15.1 Pencere yapısı (tasarımla eşleme)]]; values from the main-window mockup ([[ui-design]]).

| Region | View / controller | Framework | Size | Status | Domain |
|---|---|---|---|---|---|
| Window | `MainWindowController` + `MainViewController` (`NSSplitViewController` between title bar and status bar) | AppKit | 1440 × 900 default, min 960 × 600 | implemented | [[domain-window-layout]] |
| Titlebar | `TitlebarView` — `KovanLockup` (mark + wordmark), workspace, ⌘K button, split, "Yeni ajan"; `TitlebarDragArea` behind the controls (drag moves the window, double click zooms) | SwiftUI in `NSHostingView` | 48 pt | implemented; split has no action yet | [[domain-window-layout]] |
| Sidebar | `SidebarView` — filter chips, groups, session rows, group actions | SwiftUI | 288 pt (220–420) | implemented in SwiftUI; `NSOutlineView`, drag and drop and rename are [PLANNED] ([[ROADMAP#^f1-ui-04]]) | [[domain-window-layout]] |
| Tab strip | `TabStripView` — the group's terminals, then its editor tabs (`EditorTabButton`: code icon, file name, × on hover / in front, a dot while unsaved) | SwiftUI | 40 pt | implemented; drag and drop of terminal tabs | [[domain-window-layout]] |
| Editor tab | `EditorPaneView` — 64-pt header (code tile, file name, "Kaydedilmedi", directory; language, `Sat n, Süt n`, "Kaydet ⌘S"), the notice line (changed on disk: "Üzerine yaz" / "Diskten yükle"; save failed; editor restarted), then `EditorHostView` → `EditorContainerView` holding the window's one `EditorWebView` (Monaco); loading / failure states ("Varsayılan uygulamayla aç", "Sekmeyi kapat") | SwiftUI + AppKit (`WKWebView`) | fills the content area | implemented ([[0021-monaco-editor-tab]], [[ROADMAP#^f3-ui-08]]) | [[domain-window-layout]] |
| Pane header | `PaneHeaderView` — purpose tile, title, `StatusPill`, directory and branch, model and account controls | SwiftUI | 64 pt | implemented; the model and account menus are display-only | [[domain-accounts]] |
| Terminal surface | `TerminalHostView` → `TerminalContainerView` embedding the engine's surface | AppKit | flexible, insets 20 / 24 / 12 / 24 | implemented | [[domain-terminal-core]] |
| Assistant | `AssistantPanelView` in the inspector; input is `ComposerTextView` (AppKit text view: ⏎ sends, ⇧⏎ newline, esc back to the terminal) | SwiftUI + AppKit | fills the inspector below the context section | implemented ([[0015-side-assistant-headless-cli]]); streaming answers [PLANNED] | [[domain-window-layout]] |
| Inspector | `InspectorView` — a 40-pt tab bar (`InspectorTabBar`: honey underline, strong ink for the chosen tab) over "Oturum" (session, context window, side assistant) or "Gezgin" (`ExplorerView`); `AppModel.inspectorTab`, kept in `window.json` | SwiftUI in `NSSplitViewItem` | 300 pt (260–420), ⌥⌘I | implemented | [[domain-window-layout]] |
| Explorer | `ExplorerView` — header (root folder name, path or `destination:path`, SSH badge, refresh), the tree as a lazy list of 24-pt rows (12 pt indent per level, chevron, `folder` / `docs` icon, hidden names in secondary ink, symlinks in italics), the remote consent card, loading / empty / failure / truncated notes; click toggles a folder; a click on a local file opens it in an editor tab (the list keeps the keyboard), a double click or ⏎ / space also gives the editor the keyboard ([[0021-monaco-editor-tab]]); context menu: copy path, insert path in terminal, open in editor, open with the default app, reveal in Finder (local); esc gives the keyboard to the editor in front, otherwise the terminal; the SSH badge names the listing user (`SSH · root · sudo`); the user-switch card ("root olarak listele" / "dev olarak devam et", trying, failure). `ExplorerTreeList` is focusable: ↑ ↓, → expand / enter, ← collapse / parent, ⏎ / space open, Home / End, Page Up / Down, esc back to the terminal; a click focuses it; the focused selection has a `lineSelected` outline and is kept in view (`ScrollViewReader`) | SwiftUI (`onKeyPress`, macOS 14) | fills the inspector | implemented ([[0016-remote-explorer-over-ssh]], [[ROADMAP#^f3-ui-07]]) | [[domain-window-layout]] |
| Status bar | `StatusBarView` | SwiftUI | 28 pt | implemented | [[domain-session-state]] |
| Command palette | `PaletteView` + `PaletteModel` in an overlay owned by `App/PaletteController` | SwiftUI in a full-window `NSHostingView` | 640-pt panel over a scrim | implemented for terminals and commands; model and account scopes show an empty state | [[domain-palette]] |
| Approval card | card under the terminal output | SwiftUI | — | [PLANNED] | [[domain-approval]] |

## Stores & Services

All in `Packages/KovanUI/Sources/KovanUI/Stores/` ([[0009-stores-in-kovanui]]); `@MainActor @Observable`.

**Editor tabs** ([[0021-monaco-editor-tab]], [[sdd#15.9 Dosya düzenleyici sekmesi]]; `Editor/`). `AppModel.editors` is an `EditorStore`: `documents` (`EditorDocument`: `url`, `groupID`, `resolvedPath`, `phase` loading / ready / failed(`TextFileError`), `isDirty`, `isSaving`, `language`, `cursor`, `notice` changedOnDisk / saveFailed / editorRestarted, `stamp`), opening `order`, `activeEditorID`; in memory only. Intents: `open(_:in:focus:)` (a file already open in the group — same resolved path — comes to the front), `activate(_:focus:)` (re-reads a clean file that changed on disk), `deactivate()`, `focusActive()`, `requestClose(_:)` (unsaved → `onConfirmClose`), `close(_:)` (the previous editor of the group takes the front, else `onFrontReleased`), `closeAll(in:)`, `save(_:)`, `saveAndClose(_:)`, `overwrite(_:)`, `reload(_:)`, `dismissNotice(_:)`, `openWithDefaultApplication(_:)`; reads `documents(in:)`, `activeDocument`, `unsavedDocuments`. The page is behind the `EditorDisplaying` port (`makeDisplay`, default `EditorWebHost`; tests use a fake) and reports `EditorDisplayEvent`s (opened, dirty, cursor, save, restarted). Files go through the `TextFileStoring` port (`AppModel.textFiles`; `App/` injects `LocalTextFileStore`, the demo `DemoTextFiles`). Wiring in `AppModel`: an editor coming to the front calls `SessionStore.conceal()` (the active terminal stops drawing and counts as not viewed); any `SessionStore.focus` sends the editor to the background; `activeGroup` follows the editor in front; ⌘W closes it (`closeActiveSession`); `openInEditor(_:from:focus:)` opens a local explorer file in the session's group (never a remote one); `saveActiveEditor()`, `canSaveActiveEditor`; `removeGroup` closes the group's editors and `busySessionCount` counts its unsaved ones. `EditorWebHost`: one `WKWebView` per window (non-persistent data store, `kovan-editor://` only via `EditorSchemeHandler`, CSP on every response, navigation to anything else cancelled, inspector in debug builds), calls queued until the page reports `ready`, then `kovan.configure` with `EditorTheme.colors` (design tokens over VS Code dark); a web-content crash reloads the page and the store opens every file again.

| Type | State | Intent methods | Domain |
|---|---|---|---|
| `AppModel` | the three stores, `isInspectorVisible`, `lastError`, `assistantService` | `newShellTab(in:)`, `newGroup(named:)`, `newGroupWithShellTab()`, `focusSession(at:)`, `closeActiveSession()`, `toggleInspector()`, `requestClose(_:)`, the assistant intents (`assistantAvailability(for:)`, `sendToAssistant(_:)`, `cancelAssistant(_:)`, `resetAssistant(_:)`), `onOpenTerminalSettings`; reads: `visibleSessions(in:)`, `orderedSessions`, `shortcutIndex(of:)`, `activeGroup` | [[domain-window-layout]] |
| `SessionStore` | `sessions`, `activeSessionID` | `openShell(in:cwd:)`, `openAgent(profile:model:in:cwd:)`, `apply(_ event:from:to:)`, `focus`, `close`, `closeAll`, `setPurpose`, `rename`; applies `AgentEvent`s, `TerminalSignal`s and process exits through `SessionStateMachine.reduce`; `modelNames` (catalog lookup set by the app); `onSideEffects` hook; `addPreviewSession` for previews | [[domain-session-state]] |
| `SessionRuntime` | `meta`, `state`, `engine`, `process`, `isVisible`, classifier | — | [[domain-session-state]] |
| `WorkspaceStore` | `groups`, `accountFilter`, `workspaceName` | `createGroup`, `toggleCollapsed`, `rename`, `removeGroup` | [[domain-window-layout]] |
| `AccountStore` | `accounts`, `usage` (in memory) | `replaceAll`, `account(_:)`, `save(_:)` → validation issues, `remove(_:)`, `setUsage(_:for:)`; writes through `AccountRepository` | [[domain-accounts]] |
| `NotificationService` (`Notifications/`) | Dock count (sessions whose approval was raised in the background) | the single consumer of `SessionStore.onSideEffects`: Dock badge, optional sound (`UserDefaults` `notifications.approvalSound`, off by default), system notifications, `SessionRuntime.failureMessage`; `handleNotificationClick(_:)` expands the group and focuses the session. Policy stays in the reducer | [[domain-session-state]] |
| `SystemNotifying` (port) | — | `post`, `setDockBadge`, `playAttentionSound`, click callback; implemented by `App/SystemNotifier.swift` | [[domain-session-state]] |
| `WindowLayout` (`Stores/WindowLayout.swift`) | `sidebarWidth`, `inspectorWidth`; `WindowPreferences.inspectorTab` (`InspectorTab`: `session` / `explorer`; missing or unknown in an older `window.json` → `session`) | debounced (400 ms) saving of the window state; `AppModel.layout`. Sidebar width and inspector open / closed go to `WorkspaceRecord` (`WorkspaceStore.setLayout`); composer visibility and inspector width go to `WindowPreferencesStoring` — `FileWindowPreferences`, `window.json` in the data directory. Restored in `AppModel.restore()`, applied by `MainViewController.applyLayout()`; demo mode saves nothing | [[domain-window-layout]] |
| `SessionDependencies` | — | what `App/` injects: `any TerminalHosting`, engine factory, shell spec builder `(SessionID, URL)`, agent spec builder `(AgentLaunchRequest)`, `processStarted` / `sessionEnded` callbacks, `TerminalAppearance`, clock, `isAppActive`, `modelSwitchStrategy`, `gitBranch` (`GitBranchReader`, called off the main actor) | — |

A plain shell without shell integration becomes `idle` at its first output (an inferred `sessionStarted`). Only the active session's surface is in the view hierarchy.

**Accounts and launcher** (`Accounts/`, [[sdd#14.1 Hesap profili yaşam döngüsü]]). `AgentLauncherModel` (⌘T, the titlebar button): account, model ("CLI varsayılanı" or a catalog model of the account's provider), working directory (the active session's, `NSOpenPanel` through "Seç…"), target group; ⏎ calls `SessionStore.openAgent`; with no profiles it offers "Hesap ekle". `AccountsScreenModel` ("Hesaplar…", ⌘, / the sidebar's settings button): list, create, edit, remove, "Bağlantıyı test et", "Giriş oturumu aç", and "Hook'ları yeniden kur…" — the same reviewed hook step for an existing profile (`ProfileFormModel` mode `reinstallHooks`: after a CLI update, or to turn deciding on the card on or off; nothing else about the profile changes). `ProfileFormModel`: for Claude Code first the source of the account — **link an existing account** (`Source.existing`, the default when `ProfileServicing.existingAccounts` finds any: pick one from the list or find it by its short code / directory, `findShortCode()`; the profile then lives on the account's own directory, nothing is created there, no API key is asked, and the e-mail address becomes the plan label) or a new profile; then name (suggested from the short code until typed), badge letter (suggested until edited), colour, agent (Claude Code or Codex; Gemini disabled), optional API key (Claude Code only); for Codex the hook step says that the CLI asks the user to review and trust the hooks first; validation issues from `AccountStore.save`; the hook step shows the dry-run difference (`HookDiff`, a line diff) and writes nothing before approval — approval creates the directory, stores the key, installs the hooks and saves the profile, undoing the key when a later step fails; "Hook olmadan kaydet" saves without touching the CLI configuration. The key goes only through the secret store; the profile keeps `secretRefs["ANTHROPIC_API_KEY"]`. Removal uninstalls the hooks and deletes the secret; the profile directory is deleted only when its own checkbox is ticked, and only if Kovan made it (`ProfileServicing.ownsDirectory`) — a linked account's directory is never deleted and the dialog says so. `AccountProfile.linkedShortCode` is the short code of a linked account; the palette finds an account by it. Capture: `_attachments/2026-12-09-mevcut-hesabi-bagla-demo.png`. The port is `ProfileServicing`; `App/ProfileServices.swift` implements it and shares the secret store with the launcher. `ErrorBannerView` shows `AppModel.lastError` over the content area. Captures: `_attachments/2026-12-09-ajan-baslatici-demo.png`, `_attachments/2026-12-09-hook-kurulumu-demo.png`.

**Usage gauges** ([[sdd#14.4 Kullanım göstergeleri]]; `Views/UsagePresentation.swift`, `UsageBarView.swift`). The inspector's accounts section draws one bar per reported window of an account ("5 sa · sıfırlanma 03:08 … %58"), the status bar the most-used window of the active session's account; values come only from `AccountStore.usage`. Thresholds for usage and context: below 70 % the account colour, from 70 % honey, from 90 % the failed colour. The context section shows "Veri yok" when the CLI reported nothing, derives a percentage from tokens and adds a cost row when the CLI reports one. The launcher shows profiles of agents without an adapter dimmed with "yakında" and never selects or starts them.

**Side assistant** ([[0015-side-assistant-headless-cli]]; `Assistant/`, `Views/AssistantPanelView.swift`). The third section of the inspector, below the context window. `AssistantConversation` (one per `SessionRuntime`, in memory only): transcript, draft, busy flag, the CLI conversation to continue. `AppModel.sendToAssistant(_:)` appends the user's message, asks the `AssistantServicing` port (`App/AssistantRunner.swift`: the account's CLI run once without a terminal — the message on standard input, never on the command line, no link to the hook bridge, a time limit of ten minutes) and appends the answer or the failure; the first message opens a conversation of its own (`AssistantTurn.isFirst`), later ones continue the one the CLI named; a conversation that never got going is opened afresh. Available only for an agent tab opened with an account whose CLI has an assistant mode (`AssistantAvailability`); a shell tab, a hand-started agent and Codex get an explanation instead. Inline Markdown of answers is rendered; "Yeni sohbet" resets, "Durdur" cancels. Captures: `_attachments/2026-12-09-asistan-paneli-demo.png`.

**Terminal settings** (`TerminalSettings/`). The gear of the pane header (it replaced the "…" menu) opens a modal for the terminal: name, icon (the purpose grid with "Otomatik", moved here from the inspector — `Views/PurposeGrid.swift`), group, read-only directory / account / model, and "Sekmeyi kapat". `TerminalSettingsModel` applies what changed on save (`rename`, `setPurpose`, `move`); ⏎ saves, esc closes. Capture: `_attachments/2026-12-09-terminal-ayarlari-demo.png`.

**Keyboard focus.** `TerminalContainerView` watches left clicks of its window (a local monitor that never consumes the event) and makes the surface first responder when a click lands on it: after typing in a field elsewhere — the assistant's input — a click on the terminal gives it the keyboard back.

**Attention marks.** Rows, tabs and group headers read `AttentionMark`, derived from `SessionRuntime.state` and `isVisible` (approval > input > failed > unread); a visible session carries none, a collapsed group header shows the strongest mark of its sessions and the number of approvals when more than one waits. `ApprovalCardView` sits under the terminal while the active session has `pendingApproval`: tool, one-line command, the adapter's explanation, and either "Onay terminalde bekleniyor" or — while the hook that asked still waits (`SessionRuntime.decisionDeadline`) — the buttons "Evet, çalıştır" / "Hayır, başka yol dene". Notification text carries the session title and tool name only. Reference capture: `_attachments/2026-12-09-onay-karti-demo.png`.

**Agent events.** `apply(_:from:to:)` copies what an event carries into `SessionMeta` (agent session id, model, context usage), feeds prompts and tool calls to the `PurposeClassifier`, forwards account usage to `AccountStore` and then reduces. A model reported by its bare identifier keeps the readable name already shown; `modelNames` resolves names from the catalog. A shell tab (`accountID == nil`) whose first hook event arrives becomes a session of that agent — the CLI was started by hand — and is a shell tab again at the agent's `sessionEnded` or at the next restore. An agent launch that fails leaves an `exited` tab and throws.

**Deciding approvals on the card** ([[sdd#15.5 Onay kartı]], `Stores/SessionStore+Approval.swift`). Opt-in per profile: the hook step of the profile form has "Onayları Kovan'daki karttan ver (deneysel)" (`ProfileFormModel.decidesApprovals`, off by default), which installs the approval hook with `--decision-timeout`. When such a hook reports a request, `AgentServices` keeps its `DecisionResponder` and calls `SessionStore.approvalAwaitsDecision(_:until:)`; `resolveApproval(_:_:)` sends the answer through `SessionDependencies.sendDecision` (the adapter's `decisionOutput`, written to the waiting hook) and reduces `.approvalResolved`. Waits are ordered so each party gives up before the one behind it (`ApprovalTiming`: card 50 s, bridge 55 s, hook 60 s); after that the CLI shows its own prompt and the card says so. An answer that cannot be delivered changes nothing. A request without a waiting hook — the default — is never decidable. The buttons answer exactly the request they were shown for: a click counts only 0.4 s after the request appeared (`decisionArmingDelay`) and carries the request's identifier; while the card offers a decision, a second report of an approval (the CLI's own "needs your permission" notification) does not replace it; a newer decidable request first withdraws the offer (`withdrawDecisionOffer`) and sends the older hook back to the CLI's prompt. When the session moves on by itself or the offer runs out, `SessionDependencies.releaseDecision` lets the waiting hook go at once. Capture: `_attachments/2026-12-09-onay-karti-karar-demo.png` (`KOVAN_DEMO_ATTENTION=1 KOVAN_DEMO_DECIDABLE=1`). `KOVAN_AUTODECIDE=allow|deny` (unbundled builds) answers at once, for the end-to-end check.

**Guards around starting and ending** ([[2026-12-09-fix-inceleme-bulgulari]]). Opening and restarting re-check the tab after every wait: a tab closed while the launcher works (a Keychain prompt) starts nothing and is not written back; a process created for a tab that is gone is stopped at once; only the exit of the process a tab currently runs ends it (`processGeneration`); `isStarting` refuses a second start. A spawn failure leaves an ended tab that can be started again. A shell tab adopts an agent only on events that show it at work (`AgentEvent.startsAgentActivity`) and lets it go on `sessionEnded` or when a command leaves the foreground and the shell is back at its prompt. A waiting model change is dropped when the agent or its process ends; after a failed turn, and for an agent that never reported through hooks once its process has been up five seconds, the change is typed at once. Viewing an ended tab clears its unread mark. Removing an account clears it from its open tabs first (`SessionStore.accountRemoved`), which keep running without an account.

**Composition in `App/`** (`AgentServices`): every session, shell tabs included, gets a `SessionLink` (token registered in `SessionRegistry`, `KOVAN_*` in its environment) when a `kovan-hook` binary is available; the bridge socket is `<data dir>/run/kovan.sock`, or `<user temp dir>/kovan-<hash of the data dir>/kovan.sock` when that path would exceed the 103-byte socket path limit; a hook is accepted when its peer pid is the session's root process or a descendant (`ProcessInspector.isDescendant`); decision requests are answered `ask` at once until the approval card exists; an unbundled build uses an in-memory secret store, never the Keychain, and keeps profiles under its data directory.

**Persistence** (`Stores/Persistence.swift`): `AppModel(persistence: PersistencePorts?)` — the three repository ports. Stores mutate synchronously and hand each write to a `PersistenceWriter`, which runs them in order and reports failures through `lastError`. `AppModel.restore()` loads workspace, groups, accounts and sessions; a restored session is `exited` and a plain shell starts again when it is first shown, in its last directory or the home directory if that is gone. `close` deletes the stored session; `shutdown()` (quit) ends the processes, drains the writes, calls `flush()` and keeps the sessions. `App/` composes `GRDB*Repository` over `KovanDatabase`; `DataLocation` picks `KOVAN_DATA_DIR`, else `~/Library/Application Support/Kovan` for the bundled app, else a temporary directory for an unbundled development build.

**Restarting an ended session** (`Stores/SessionStore+Restart.swift`, [[sdd#10.3 Claude Code adaptörü]] "Devam ettirme"). `canRestart(_:)` / `canResume(_:)` / `restart(_:resume:)`: a session whose process ended starts again in the same tab — a shell in its last directory, an agent tab with the same account and model, continuing the CLI's own conversation (`AgentLaunchRequest.resume = agentSessionID`) or beginning a new one. The engine's signal and size streams keep one consumer for the life of the tab; a restarted process gets the grid the terminal already has. After a relaunch a restored shell starts when it is first shown, a restored agent tab waits: `EndedSessionView` under the terminal says the session ended and offers "Devam ettir" / "Yeni başlat" (agent) or "Yeniden başlat" (shell). `AppModel.restartSession(_:resume:)` reports failures through `lastError`.

**Agent status from terminal activity** (`Stores/SessionStore+Activity.swift`, [[sdd#12.2 Kurallar]]). Hooks may never arrive (Claude Code skips them in an untrusted folder or under `allowManagedHooksOnly` / `disableAllHooks`; Codex runs them only once trusted), so an agent tab's status is also read from its PTY: `start` gives every process an `ActivityMeter` (lock-protected `AgentActivityInference`) fed with the time of each output batch and each key press — never their content; `watchAgentActivity` runs a 0.5 s loop for agent tabs only (from `start`, or when a shell tab adopts a hand-started agent) and `evaluateAgentActivity` hands the result to the reducer as `.inferred`, where a status-carrying hook event of the last 30 s still wins. The loop stops when the process ends, the agent leaves the tab or the tab closes — [[2026-12-09-fix-session-state-agent-status-badge]].

**Session info in the inspector** (`Stores/SessionStore+GitBranch.swift`, [[sdd#14.4 Kullanım göstergeleri]]). `refreshGitBranch(_:)` reads the branch of the session's directory off the main actor and drops the answer when the directory changed meanwhile; it runs when a tab is created or shown, on OSC 7 and on `sessionStarted` / `toolDidRun` / `turnCompleted` / `turnFailed` (`AgentEvent.mayChangeGitBranch`). A new branch is fed to the purpose classifier (weight 1.0, below the margin: it never changes the icon alone). Model and context also come from the CLI's transcript (`App/AgentServices.swift` reads it after each hook event, off the event loop); a `contextUpdated` without cost keeps the status line's last cost. The helpers that turn a hand-started agent tab back into a shell tab live in `Stores/SessionStore+HandStarted.swift` — [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]].

**Ordering and closing.** `SessionStore.move(_:to:at:)` (`Stores/SessionStore+Ordering.swift`) renumbers the affected groups densely and writes `reorder` / `move`; `WorkspaceStore.moveGroup(_:to:)` writes `reorderGroups`; the tab strip reorders the active group's tabs by dragging with the same intent, and `⌘1…9` follow the order. `AppModel.removeGroup(_:)` closes a group's sessions and removes it. `SessionStore.needsCloseConfirmation(_:)`: an agent tab with a live CLI, or a shell that runs a command (`TerminalProcess.hasRunningChildren`), asks before it is closed; a shell at its prompt closes at once. Every "close" of the UI goes through `AppModel.requestClose(_:)` (⌘W, the palette, the pane header menu), which calls the app's `onConfirmClose` when work is in progress; the sidebar asks with its own sheet (⌫, context menu, group removal). A restarted tab is first sent a terminal reset (leave the alternate screen, mouse reporting and bracketed paste off, cursor shown).

**Explorer** ([[0016-remote-explorer-over-ssh]]; `Explorer/`, `Views/ExplorerView.swift`). `SessionRuntime.explorer` is an `ExplorerTree` per session (in memory only): `location` (the root), `root` / `nodes` (`ExplorerNode`: listing, loading, error), `expanded`, `allowedTargets`; intents `show(_:using:)` (moves the root and keeps expanded folders below it on the same machine; lists a local root again on every show, a remote one only if it never loaded), `hide()`, `toggle(_:)`, `refresh()`, `allowRemote()`, `contentMayHaveChanged()` (a finished command, OSC 133 D: a shown local tree lists again, a hidden one on its next show; never a remote tree); `rows` flattens the visible tree; answers of superseded requests are dropped. `SessionRuntime.explorerLocation` is `.remote(remoteTarget, path: remoteDirectory)` while an interactive `ssh` runs in the foreground (parsed by `SSHCommandLine` in the foreground watcher before the arguments are dropped; `SessionStore.noteRemoteTarget`), otherwise `.local(meta.workingDirectory)`. The remote directory comes from `remoteWorkingDirectory` signals and is forgotten when the connection ends or a local OSC 7 arrives.

*User switch* (2026-12-10, [[0016-remote-explorer-over-ssh]] "Kullanıcı geçişi"): while `ssh` runs, a prompt title (`RemotePrompt`) sets `SessionRuntime.remoteUser` and, until the remote shell sends OSC 7 (`remoteReportsDirectory`), the directory (`~user/…`); a title seen just before ssh was recognised (`lastPromptIdentity`) is adopted; a local title is never used. `show(_:remoteUser:using:)` keeps `base` (the session's directory, `.login`) and lists `location` (`listingLocation()`). `loginUsers` is learned from listings (`ExplorerListing.user`), or from one home listing when the root failed as the login user. `switchedUser` / `offersElevation` drive the card; `allowElevation()` tries `.sudo` then `.direct` (errors about the directory itself count as success), keeps `ElevationState.granted` for the session, or records `.failed`; `declineElevation()` stops asking. *Keyboard* (`ExplorerTree+Selection.swift`): `selection`, `select(_:)`, `moveSelection(_:)` (page = 10), `expandOrEnter()`, `collapseOrParent()`, `activateSelection()` (returns a file to open); collapsing a folder moves an inner selection to it. The port is `AppModel.explorerService` (`DirectoryListing`): `App/` injects `FileSystemExplorer`, the demo `DemoExplorerService`. Captures: `_attachments/2026-12-10-sag-panel-oturum-demo.png`, `_attachments/2026-12-10-sag-panel-gezgin-demo.png`.

`[PLANNED]`: `KeymapService`.

## Views

None yet.

## AppKit Bridges

| Bridge | File | Notes |
|---|---|---|
| `MainWindowController` | `App/MainWindowController.swift` | `.fullSizeContentView`, transparent title bar, hidden title; re-centres the traffic lights in the 48-point bar after show, resize and leaving full screen |
| `MainViewController` | same | title bar and status bar as `NSHostingView`s (title bar with `safeAreaRegions = []`), `NSSplitViewController` in between; hosting controllers with `sizingOptions = []`; divider colour from the tokens |
| `TerminalHostView` / `TerminalContainerView` | `Views/TerminalHostView.swift` | `NSViewRepresentable`; swaps the engine-provided surface view, pins it with the terminal insets and makes it first responder. The surface is opaque to the UI ([[0012-engine-provides-surface]]) |
| `SidebarOutline` (`Views/Sidebar/`) | `SidebarOutline.swift` (representable), `SidebarOutlineController.swift` (data source, delegate, link to the stores), `SidebarOutlineNSView.swift`, `SidebarRows.swift`, `SidebarDropResolver.swift` | `NSOutlineView` ([[0001-swift6-swiftui-appkit-hybrid\|ADR-001]]): groups are parents, sessions children; the SwiftUI rows are hosted in the cells and let mouse events fall through to the outline; disclosure triangles, indentation and selection drawing are off so the design shows. Structure changes are applied incrementally (`applyStructure`: rows that left are removed, rows that came are inserted; only a change of the group list or of the order inside a group reloads), so a new tab costs one row. Expansion goes through `WorkspaceStore.toggleCollapsed` only; selection follows `activeSessionID`; a click focuses a session, the arrow keys only move the selection until ⏎. Drag and drop: reorder inside a group, move to another group (onto its header or between its rows), reorder groups — `SidebarDropResolver` turns a drop proposal into a store intent (pure, unit-tested). Inline rename (double click / context menu), context menus (session: rename, move to group, close; group: rename, new shell tab here, remove) |
| `TitlebarDragArea` | `Views/TitlebarDragArea.swift` | `NSViewRepresentable` behind the title bar's controls: a click drags the window (`performDrag(with:)`), a double click does what System Settings asks (`AppleActionOnDoubleClick` → `TitlebarDoubleClickAction`: zoom for "Maximize" / "Fill" / unset, minimise, nothing; nothing in full screen). The SwiftUI bar would otherwise take these clicks. Lockup and workspace name do not hit-test, so they count as empty bar. Mapping tested in `TitlebarDoubleClickTests` |
| `WindowSnapshot` | `App/WindowSnapshot.swift` | renders the frame view's layer tree and flattens it over the window colour |

Deviation from the design: the split items are plain `NSSplitViewItem`s, not `sidebarWithViewController` / `inspectorWithViewController`, because those apply system materials and insets that fight the custom chrome.

## Commands & Shortcuts

Menu commands are built in `App/MainMenu.swift` (selectors in `AppCommands`, implemented by the app delegate; window-level ones by `MainWindowController`). Defaults from [[sdd#15.8 Klavye kısayolları (varsayılan)]]; rebinding through `config.toml` is `[PLANNED]`.

| Shortcut | Action | State |
|---|---|---|
| ⌘T / ⌘⇧T | New agent (launcher) / new plain shell tab | implemented |
| ⌘W | Close tab (asks when work is in progress; an editor with unsaved changes asks "Kaydet / Kaydetme / Vazgeç") | implemented |
| ⌘S | Save the editor in front — the page handles it itself; File → "Kaydet" (`AppCommands.saveFile`, enabled while an editor is ready) when the page does not have the keyboard | implemented |
| ⌘Z / ⇧⌘Z / ⌘X | Edit menu Undo / Redo (`undo:` / `redo:`) and Cut, for text views and the editor | implemented |
| ⌘1 … ⌘9 | Go to the n-th session in sidebar order | implemented |
| ⌘[ / ⌘] | Previous / next tab in group — terminals and editors alike (`TabRef`), wrapping — `AppModel.focusAdjacentTab(_:)` | implemented |
| ⌥⌘↑ / ⌥⌘↓ | Previous / next group that has tabs, to the tab used last there (`group.previous`, `group.next`) — `AppModel.focusAdjacentGroup(_:)` | implemented |
| ⌘K | Command palette (`palette.open`) | implemented |
| — | Kovan menu: "Güncellemeleri Denetle…", "Güncellemeleri Otomatik Denetle" (Sparkle's own setting), "Beta Sürümlerini Al" — disabled without an updater ([[0020-sparkle-updates]]) | implemented |
| ⌘⇧M / ⌘⇧A | Switch model (`palette.models`) / account (`palette.accounts`) | implemented |
| ⌘⇧N | New tab group | implemented |
| ⌘, | Accounts | implemented |
| ⌥⌘I / ⌘0 | Toggle inspector / sidebar | implemented |
| ⌘⇧U | Next session waiting for the user: approvals first, then questions; opens a collapsed group; beeps when nothing waits — `AppModel.focusNextWaiting()` | implemented |
| ⌘D / ⌘⇧D | Split vertically / horizontally | `[PLANNED]` (phase 2) |
| ⌘F / ⌘G / ⌘⇧G / ⌘E | Find, find next / previous, use selection for find — the standard find actions (`performFindPanelAction:`), answered by the engine's surface with its own find bar | implemented |
| ⌘↑ / ⌘↓ | Previous / next command (OSC 133) | `[PLANNED]` |

**In an editor tab** (`EditorKeyPolicy`, [[0021-monaco-editor-tab]]): ⌘Z, ⇧⌘Z, ⌘S, ⌘F, ⌥⌘F, ⌘G / ⇧⌘G, ⌘E, ⌘D, ⌘L / ⇧⌘L, ⌘/, ⌘C / ⌘X / ⌘V / ⌘A, ⌥⌘[ / ⌥⌘], ⌘ / ⇧⌘ arrows and ⌘⌫ go to Monaco; every other ⌘ key reaches the menu first (`EditorWebView.performKeyEquivalent`), so ⌘K, ⌘T, ⌘W, ⌘1…9, ⌘[ / ⌘], ⌥⌘I, ⌘0 work as in a terminal; Monaco's ⌘K chords do not.

Action ids exist in the design only for the five `[keys]` entries of [[sdd#19. Yapılandırma]]; the rest are assigned at implementation.

## Command Palette

`Palette/` — [[sdd#16. Komut paleti (⌘K)]]; mockup `Design/command-palette/`. Capture: `_attachments/2026-12-08-palet-demo.png`.

| Piece | Notes |
|---|---|
| `PaletteMatcher` | pure fuzzy matcher: best alignment by dynamic programming with integer scores (prefix 30, word start 24, camel hump 14, consecutive 20, gaps negative); Turkish folding one scalar per character, so highlight ranges are exact ("odeme" finds "ödeme-servisi") |
| `PaletteItemSource` (internal protocol) | `section`, `items()`; sources: terminals, commands, `ModelItemSource`, `AccountItemSource` (`Palette/SwitchingSources.swift`) |
| `PaletteModel` (`@MainActor @Observable`) | `present(scope:query:)`, `setQuery`, `setScope`, `cycleScope`, `moveSelection`, `runSelected`, `onDismiss`. Ranking: score, then recency (in memory), then terminals of the active group first, then source order |
| Scopes | terminals, models, accounts, commands (`PaletteScope`); no text prefixes — the design defines none |
| Items today | every open terminal (title, group, account badge, model, status, `⌘n`); commands: new agent (launcher), new shell tab, new group, resume / start new / restart for an ended active session, close tab, next session waiting (while one waits), accounts, toggle inspector, toggle composer, go to tab 1–9; models: one row per catalog model and per account of the same CLI, the current account first, the hint on the right says what will happen (`şu an`, live, after the turn, new tab, unavailable); accounts: profile, plan label, usage when known. Section order in the general scope: terminals, commands, models, accounts. A strip under the field names the target tab in the model and account scopes; a shell tab shows an empty state in the models scope |
| Presentation | an overlay inside the main window (scrim + panel), not a child window: the window stays key, focus returns with `makeFirstResponder`, and the window snapshot captures it. ⌘K toggles; ⌘⇧M / ⌘⇧A open the model / account scope |
| Keys | ↑ ↓ move, ⏎ run (model / account rows: apply to the active tab), ⌥⏎ apply in a new tab ([[sdd#14.3 Değiştirme semantiği]]), ⇥ / ⇧⇥ change scope, esc close, backspace on an empty field leaves a narrowed scope; handled through the text field's `doCommandBy`, so IME composition keeps working |

Launch switches for captures: `KOVAN_OPEN_PALETTE=1`, `KOVAN_PALETTE_QUERY`, `KOVAN_PALETTE_SCOPE`. Capture of the models scope: `_attachments/2026-12-09-palet-modeller-demo.png`.

**Switching** (`Stores/SessionStore+Switching.swift`, `Switching/`): `SessionStore.switchModel(_:to:account:inNewTab:)` asks the injected `SessionDependencies.modelSwitchStrategy` (the app answers from `AdapterRegistry`): `injectInput` writes the text to the process and updates the model optimistically — the CLI's later `modelChanged` stays the source of truth; while a turn runs the switch is held in `SessionRuntime.pendingModelSwitch` and typed when the session is `idle` / `completed` / `awaitingInput`; restart strategies and another account's row open a new agent tab (same directory and group) and keep the old one; `unsupported` reports `SessionError.modelSwitchUnsupported`. `switchAccount(_:to:)` always opens a new agent tab. `SwitchingChoices` builds the same choices for the palette rows and for the pane header's model and account menus (`SwitchingMenus`). `AppModel.modelCatalog` is set by the app.

## Design Tokens & Assets

Source of truth: the design system export in `Design/design-system/` ([[ui-design#Tasarım sistemi]]); summary in [[sdd#Ek C — Tasarım token'ları (koyu tema)]]. Aligned in [[2026-12-09-feat-app-design-system-alignment]].

- `Theme/DesignTokens.swift` — `KovanColor` with the design system's token names (dark values): `surface*`, `line*`, `ink*`, `honey*` / `onHoney` / `focusRing` / `scrim`, `status*` + `status*Soft`, `purpose(_:)`, `account(_:)`, `diff*`, `termGutter`, `onAccount`. Raw values live in `KovanColor.Hex` (used by the contrast tests). Account tokens `account.teal|pink|violet|lime|sky|apricot|sand|sage`; legacy `account.peach` / `account.lilac` render as apricot / sage. Scales `KovanSpace`, `KovanRadius`, `KovanSize`; `KovanMetrics` forwards to them and keeps palette metrics the system does not define. `View.kovanOverlayShadow()` = `shadow-overlay`. Views carry no literal colour.
- `Theme/KovanFont.swift` — Inter / JetBrains Mono registered from the bundled TTFs; `KovanTextStyle` (display, title, heading, body, bodyStrong, small, caption, overline, terminal, terminalStrong, monoSmall, kbd) applied with `.kovanText(_:)`.
- `Theme/KovanIcon.swift` + `Theme/SVGPath.swift` — the 29 UI icons and 9 purpose icons with the design system's path data (circles as two arcs, `more` filled); stroke 1.75, 2.4 only for 12-pt chevrons / arrows (`IconView.arrowLineWidth`).
- `Theme/StatusGlyph.swift` — `StatusShape` / `StatusGlyph`: running filled circle with a 1.6 s pulse (stops under Reduce Motion), waiting hexagon, done ring, failed diamond, idle dot; 12 pt (11 on group headers). Used by rows, tabs, group headers, pills, palette rows and the status bar.
- `Theme/KovanLogo.swift` — `LogoMark` (honey hexagon + `>_`, 64-unit grid), `KovanWordmark`, `KovanLockup` (min 80 pt; title bar). Accessibility label `logo.accessibility`.
- `Theme/TerminalTheme.swift` — `TerminalAppearance` of the dark theme; selection `line-selected`; the 16 ANSI colours are Kovan's own (the design system defines none).
- `Views/Components.swift` — shared components after the design system: `AccountBadge` (14/16/18/28), `StatusPill`, `SectionLabel` (overline), `Kbd`, `ButtonKbd`, `KovanButtonStyle` (primary / secondary / ghost, 32 / 36, `onWash`), `KovanIconButtonStyle` (28 / 32 / 36), `FilterChip`, picker and field styles, `kovanFocusRing` (2 pt, 2 pt offset). `Accounts/OverlayComponents.swift` holds the overlay panel parts.
- `Theme/PointerCursor.swift` — `View.kovanPointerCursor(_:)`: the pointing hand over clickable controls, as the design system's `cursor: pointer` (macOS 15+: `pointerStyle(.link)`, macOS 14: `onContinuousHover`); off while disabled. Applied in `KovanButtonStyle`, `KovanIconButtonStyle`, `FilterChip`, every `.plain` button (tabs, palette rows, pickers, purpose grid, overlay rows) and the sidebar rows (except while renaming).
- `App/Assets.xcassets/AppIcon.appiconset` — app icon (16…1024; 64 and below from the small variant); `scripts/make-app.sh` turns the same PNGs into `AppIcon.icns` ([[workspace-map#Xcode Project]]). The Dock caches the icon by the bundle's modification date; the Xcode target's "Refresh Bundle Date" phase keeps it current ([[workspace-map#Known Issues / Gotchas]]).

Tests: `Tests/KovanUITests/DesignSystemTests.swift` — account token mapping, WCAG contrast of every text pair (≥ 4.5:1), `line-control` and `focus-ring` (≥ 3:1), status mapping, icon paths inside the 24 grid, badge metrics.

`[PLANNED]`: light theme (values in the design system's `light` column, Faz 3).

## Localization

`Resources/Localizable.xcstrings` in `KovanUI` — every user-visible string, English (source) and Turkish, keyed by purpose (`sidebar.filter.title`, `status.running`, …). `Strings` picks the localization from the user's preferred languages itself, so the SwiftPM-built executable (no Info.plist) is localized too; the app target reads menu titles through `KovanStrings.text(_:)`.

## Accessibility

Editor tabs are single elements: the file name as label, "Kaydedilmedi" as value while unsaved, button trait (plus selected in front), the default action brings it to the front, a named action closes it. Explorer rows are single elements: the name as label, "klasör" / "açık klasör" / "dosya" as value, button trait (plus selected for the keyboard selection), the default action toggles a folder or opens a local file; the selected inspector tab carries the selected trait. Otherwise none yet. `[PLANNED]`: sidebar row label "title, account, model, status" ([[sdd#15.2 Sidebar uygulaması]]); VoiceOver navigation of sidebar / tabs / inspector and contrast ≥ 4.5:1 (NFR-11); automated contrast tests ([[sdd#15.7 Tema ve tasarım token'ları]]).

## Quality Gate

Defaults until the sub-project is scaffolded (scheme name `Kovan` is *(proposed)*):

```bash
swift format lint --strict --recursive App Packages/KovanUI
swiftlint lint --strict App Packages/KovanUI
swift build --package-path Packages/KovanUI
swift test --package-path Packages/KovanUI
xcodebuild -project Kovan.xcodeproj -scheme Kovan -destination 'platform=macOS,arch=arm64' build
# ONLY if a window region, the palette, the launcher or the approval card changed:
xcodebuild -project Kovan.xcodeproj -scheme Kovan -destination 'platform=macOS,arch=arm64' test
! grep -rln "import SwiftTerm" App Packages/KovanUI --include=*.swift
```

## Known Issues / Gotchas

- [x] The package that holds the stores and services: `KovanUI` — [[0009-stores-in-kovanui]].
- [ ] [REVIEW NEEDED] The editor tab was exercised with a real `WKWebView` in `EditorPageTests` (Monaco loads through `kovan-editor://`, opens, reports the language, saves, replaces) but not with real key or mouse input: whether WebKit hands ⌘Z / ⌘F / ⌘S to the page and other ⌘ keys to the menu as `EditorKeyPolicy` expects, IME (Turkish dead keys), and whether the language workers (JSON, CSS, HTML, TS) start from the custom scheme or fall back to the main thread — [[manual-verification]] step 19.
- [ ] [REVIEW NEEDED] A window cannot be captured from the screen without the Screen Recording permission; `WindowSnapshot` renders the layer tree in software, so the GPU path is not what the reference image shows.
- [ ] [REVIEW NEEDED] When the app is started from a shell whose environment sets `ZDOTDIR` (some tools do), Kovan's shells read the startup files from there, as zsh would — automated runs clear it (`env -u ZDOTDIR`) to keep to a temporary home.
- [ ] [REVIEW NEEDED] Deciding on the card was verified end to end with the stand-in CLI only (`scripts/e2e-agent.sh`, scenario 4: the waiting hook prints the decision JSON). Whether Claude Code accepts that output, what it does with a hook that waits 60 s, and "allow for this session" need a real CLI ([[ROADMAP#^f0-agt-01]]). The buttons are mouse-only.
- [ ] [REVIEW NEEDED] System notifications (delivery, the permission prompt, click-through) need the bundled, signed app and were not exercised; the unbundled build only drives the Dock badge and sound. The permission is asked at the first notification.
- [ ] [REVIEW NEEDED] The approval sound has no settings screen yet; it is the `UserDefaults` key `notifications.approvalSound`.
- [ ] [REVIEW NEEDED] Resuming an agent tab was exercised with fakes only (`claude --resume <id>` against a real CLI is unverified). The restart buttons are mouse-only; there is no shortcut or palette command for them yet.
- [ ] [REVIEW NEEDED] The agent path was exercised end to end with a stand-in script that calls the installed hook commands, not with a real agent CLI ([[ROADMAP#^f0-agt-01]]).
- [x] The pane header shows the running command of a shell tab (`SessionRuntime.foregroundProcess`, arguments stripped); `SessionRuntime.isAlternateScreenActive` is kept current (its first user, the composer, is gone) — [[2026-12-09-feat-on-plan-sureci-ve-alternatif-ekran]].
- [ ] [REVIEW NEEDED] Palette navigation keys and the assistant input's ⇧⏎ are covered by unit tests of the AppKit command handling, not by driving the running app. Palette rows are built when it opens; statuses do not update while it is open.
- [ ] [REVIEW NEEDED] The find bar is the engine library's own view: its look does not come from the design tokens and its labels are not in the String Catalog ("Find", "Word"). Searching itself was not driven (only opening the bar was captured).
- [ ] [REVIEW NEEDED] ⌘D (split) is not implemented. The navigation shortcuts were not pressed on a real keyboard.
- [ ] [REVIEW NEEDED] Model switching was exercised with fakes only: `/model <id>` typed into a real Claude Code session, the deferred switch after a turn (the prompt may not be empty) and the palette's ⌥⏎ key binding (`insertNewlineIgnoringFieldEditor:`) on a real keyboard are unverified. The pane header menus cannot be opened in snapshot mode.
- [ ] [REVIEW NEEDED] `AppModel.removeGroup` closes in rounds until the group is empty, but an agent launch still in flight for that group can add a tab after the last round. Leaving the accounts screen through ⌘K / ⌘T now discards a typed key (`MainWindowController`), covered by reading only: the window controller has no tests.
- [ ] [REVIEW NEEDED] The time to open a tab still grows with the number of tabs in the active group (≈ 25 ms with a few, ≈ 50 ms with forty): the tab strip and every row re-evaluate when the session list changes. NFR-04 (50 sessions, 10 active at 120 fps) is unmeasured.
- [ ] [REVIEW NEEDED] The side assistant was verified end to end with a stand-in CLI only (`scripts/e2e-agent.sh`, scenario 7). With a real CLI: the tone of answers under `--permission-mode plan`, the fields of the JSON result, the wait for long answers (no streaming yet). The terminal settings window and the click-to-focus fix were checked with captures and unit tests, not by hand.
- [ ] [REVIEW NEEDED] Sidebar and tab-strip interaction was not driven by hand (the screen was locked): real drag and drop, inline rename focus, context menus, ⏎ / ⌫, the confirmation sheets and VoiceOver announcements. A one-off experiment with synthetic mouse events showed that a click on a session row focuses it and a click on a group header collapses the group; it is not kept as a test because the outline's mouse tracking stops the test process's main run loop.
- [x] The session context menu has "Amaç ▸" (the purposes, back to automatic) and "Hesapla aç ▸" (a new agent tab with another account in the same directory and group, [[sdd#14.3 Değiştirme semantiği]]); its "close" asks like ⌘W — [[2026-12-09-feat-palet-komutlari-ve-baglam-menusu]].
- [ ] [REVIEW NEEDED] The launcher and the accounts screen were checked with captures and model-level tests only: real key presses through `OverlayKeyMonitor` (a local event monitor that keeps keys away from the terminal while an overlay is open), the `NSOpenPanel` sheet and the error banner's appearance were not exercised. The app target has tests of its own now (`AppTests/`), but not for the window controller and the menus.
- [ ] [REVIEW NEEDED] The inspector is resizable between 260 and 420 points (default 300) so that its width can be kept; the range is an assumption. A real divider drag was not exercised. The unbundled build does not remember its window frame (`setFrameAutosaveName` only when bundled), so it writes no preferences domain; tests keep window preferences in temporary files.
- [ ] [REVIEW NEEDED] Usage and context thresholds (70 % / 90 %) and the reset text ("sıfırlanma 14:30") are not given by the design; the mockup titles the section "HESAP KULLANIMI" and draws one bar per account.
- [ ] [REVIEW NEEDED] "Hook olmadan kaydet" lets a profile be saved without hooks — the design text only describes approval ([[sdd#14.1 Hesap profili yaşam döngüsü]]); such a session shows no agent status.
- [ ] [REVIEW NEEDED] The fonts are in the `KovanUI` resources (`Resources/Fonts/` inside the package), not in a top-level `Resources/Fonts/` as the design says — SwiftPM resources must live inside their target.
- [x] The port protocols the stores use are defined — [[core-map#Repositories]], [[terminal-map#Engine Abstraction]].
- [ ] [REVIEW NEEDED] `AccountStore`, `NotificationService` and `KeymapService` are named in [[sdd#5.1 Katmanlar]] but have no API in the design.
- [x] `TerminalSurfaceView` wraps the surface the engine provides; Kovan writes no Metal renderer for the MVP — [[0012-engine-provides-surface]].
- [x] Composer default (Q6) is moot: the composer was removed — [[0015-side-assistant-headless-cli]].
- [ ] [REVIEW NEEDED] Only the dark theme has token values; the light set is phase 3.
- [x] The pointing hand over buttons, the title bar's double click (zoom and back) and the Dock icon were confirmed by the lead with a real mouse in the Xcode build (2026-12-09) — [[2026-12-09-fix-window-layout-cursor-dock-icon-titlebar]], [[2026-12-09-fix-repo-bundle-date-script-sandbox]]. Dragging the window by the title bar was not reported separately.
- [ ] [REVIEW NEEDED] Over the empty background of an overlay that covers the terminal, the terminal's cursor rect may still show the I-beam until the pointer reaches a control (its rects are SwiftTerm's own and cannot be narrowed from Kovan).
