---
title: Terminal Map — KovanTerminal and shell integration
type: map
project: terminal
domains: [terminal-core, session-state, agent-adapters, security]
status: scaffolded
updated: 2026-12-11
source_commit: ea89b2c
description: Inventory of KovanTerminal — TerminalEngine abstraction and engine adapters, TerminalSignal cases, PTY and process types, injected environment variables, process inspector, shell integration, emulation coverage, performance targets. Not scaffolded; all entries planned from the SDD.
aliases: [Terminal haritası]
tags: [type/map, project/terminal]
related: ["[[methodology]]", "[[core-map]]", "[[HOME]]"]
---
# Terminal Map — KovanTerminal and shell integration (`Packages/KovanTerminal/`, `Resources/`)

> [!info] Bakım
> Updated after every change in `Packages/KovanTerminal/**`,
> `Resources/shell-integration/**` or `Resources/terminfo/**`. Do not edit manually without
> running the workflow. Status: IMPLEMENTED — engine contract, SwiftTerm adapter, PTY host, session environment, process inspector and shell integration; the app does not use the last two yet.

Standards: [[methodology#Terminal Standards (Engine, PTY, Shell Integration)]].

## Stack

| Component | Planned (source/ADR) | Installed (Package.swift) |
|---|---|---|
| Language | Swift 6, strict concurrency | — |
| Engine (MVP) | SwiftTerm behind `TerminalEngine` — [[0002-terminal-engine-abstraction]]; surface, Metal renderer and keyboard come from the engine — [[0012-engine-provides-surface]] | SwiftTerm `1.99.6` (exact) in `Packages/KovanTerminal/Package.swift` |
| Engine (fallback) | libghostty (Zig core, C API, XCFramework, pinned commit) — only if the targets are missed on target hardware; spike deferred ([[ROADMAP#^f0-term-02]]) | — |
| PTY | `forkpty(3)`, `DispatchSource` read source with batched reads (linger ≈ 100 µs once a batch holds ≥ 1 KiB) — [[sdd#9.1 PTY oluşturma]] | — |
| Process data | `libproc`, `sysctl(KERN_PROCARGS2)`, `tcgetpgrp` — [[sdd#9.3 Süreç denetleyici (ProcessInspector)]] | — |
| Terminal identity | `TERM=xterm-256color`; custom `xterm-kovan` terminfo later | — |
| Measurement | `os_signpost`, `XCTMetric` — [[sdd#21.5 Performans testleri]] | — |

## Package Layout

```
Packages/KovanTerminal/
├── Package.swift                      KovanCore + SwiftTerm 1.99.6 (exact)
├── Sources/KovanTerminal/
│   ├── Engine/TerminalEngine.swift    TerminalEngine, TerminalSurface, GridSnapshot, TerminalAppearance, TerminalColor, TerminalEngines
│   ├── Engine/SwiftTermEngine.swift   the only file that imports SwiftTerm
│   ├── Engine/SignalParsing.swift     OSC 133 / OSC 7 payload parsing (local vs remote host, `LocalHost`), bounded text
│   ├── PTY/PTYHost.swift              actor: spawn, terminate, terminateAll; PTYError
│   ├── PTY/PTYHandle.swift            one child: write, resize, exit; batched reader; PTYExit
│   ├── PTY/SessionEnvironment.swift   SessionEnvironment, SessionLink, LoginShell
│   ├── PTY/TerminalHosting.swift      TerminalProcess, TerminalHosting (what the UI depends on)
│   ├── Process/                       ProcessInspector, ProcessArguments, ForegroundProcessWatcher, GitBranchReader
│   ├── Explorer/                      LocalDirectoryReader (+ ExplorerLimits), RemoteDirectoryReader (+ BoundedProcess), FileSystemExplorer
│   ├── ShellIntegration/              ShellIntegration, ShellIntegrationInstaller
│   └── Resources/shell-integration/   kovan.zsh, kovan.bash, kovan.fish, bash-rcfile.bash, zsh/ stubs (copied resource)
└── Tests/KovanTerminalTests/          98 tests (explorer readers, bounded process, local / remote OSC 7 included): PTYHost (real children), environment, signal parsing, engine adapter, inspector, watcher, shell integration (real zsh and bash)
```

`[PLANNED]`: `Resources/terminfo/` (custom `xterm-kovan`).

## Explorer Readers

`Explorer/` — the `DirectoryListing` port of `KovanCore` for the inspector's explorer ([[0016-remote-explorer-over-ssh]], [[domain-window-layout]]).

| Type | Notes |
|---|---|
| `ExplorerLimits` | excluded names (`.git`, `.svn`, `.hg`, `CVS`, `.DS_Store`, `Thumbs.db`), at most 5000 entries per directory (rest reported as truncated), names up to 1 KB; sorting in explorer order |
| `LocalDirectoryReader.list(_:)` | `FileManager` + `lstat` / `stat`: a symbolic link to a directory is a directory, a dangling one a `symlink`; `EACCES` / `EPERM` → `permissionDenied`, missing / not a directory → `notFound` |
| `RemoteDirectoryReader.list(_:path:)` | one `/usr/bin/ssh` run: Kovan's options first (`-T -q`, `BatchMode=yes`, `ConnectTimeout=8`, `ControlMaster=no`, `ClearAllForwardings=yes`, `ForwardAgent=no`, `ForwardX11=no`, `PermitLocalCommand=no`, `RemoteCommand=none`, `RequestTTY=no`), then the user's connection options, `--`, destination, `sh -s`; the POSIX listing script on stdin (path single-quoted; nil = `$HOME`); output: marker `KOVAN-LIST-1`, the resolved path, `d` / `l` / `f` + name records, NUL-separated; exit 12 not found, 13 denied; ssh's messages → `authenticationRequired` / `connectionFailed`. 10 s, 4 MB. Access (2026-12-10): `.login` runs `sh -s`; `.sudo(user:)` runs `sudo -n -H -u <user> sh -s` on the login connection; `.direct(user:)` logs in as the user (`SSHTarget.replacingUser`); invalid user names are refused before ssh runs. The script resolves `~` / `~user/…` (user name checked, unknown user → 12) and reports `id -un` after the marker (`ExplorerListing.user`); a refused sudo (any non-255 failure under `.sudo`) or a refused direct login → `elevationFailed` |
| `BoundedProcess` | runs a helper with its input at once; stdout / stderr read on utility queues, stopped at the byte limit or the timeout |
| `FileSystemExplorer` | the port: local listings on a detached task, remote ones through `RemoteDirectoryReader`; injected by `App/` |
| `LocalTextFileStore` | actor, the `TextFileStoring` port of `KovanCore` for the editor tab ([[0021-monaco-editor-tab]]): reads UTF-8 only (BOM remembered), NUL in the first 8 KB or invalid UTF-8 → `notText`, over 10 MB → `tooLarge`; writes through symbolic links to the target with a temporary file on the same volume and `FileManager.replaceItemAt` (permissions and xattrs kept; a missing file is written atomically); a write that expects a stamp (modification date + size) stops with `changedOnDisk`. Tests: `TextFileStoreTests` (temporary directories only) |

## Engine Abstraction

`Engine/TerminalEngine.swift` — the contract of [[0012-engine-provides-surface]] (text in [[sdd#ADR-002 — Terminal motoru: soyutlama + iki aday]]).

| Protocol / type | Member | Purpose |
|---|---|---|
| `TerminalEngine` (`AnyObject`, `Sendable`) | `feed(_ bytes: [UInt8])` | PTY output; any thread |
| | `setInputHandler(_:)` | bytes for the PTY: keys, paste, mouse, query replies; handler may run on any thread |
| | `signals: AsyncStream<TerminalSignal>` | OSC signals; single consumer, newest 256 buffered |
| | `sizeChanges: AsyncStream<TerminalSize>` | grid size after a surface resize; newest only |
| | `@MainActor encodePaste(_:)` | wraps in bracketed-paste markers when the program enabled mode 2004 |
| | `snapshot(rows:) async -> GridSnapshot` | text of visible rows (clamped to the grid) |
| | `bufferText(lastLines:) async -> [String]` | the last lines of the active buffer, scrollback included (SwiftTerm `getBufferAsData` under the terminal lock; padding, NUL cells and trailing empty lines dropped — `BufferText.lastLines`); the side assistant's context (2026-12-11, [[ROADMAP#^f3-agt-03]]) |
| | `@MainActor makeSurface()` | the one surface of the engine |
| `TerminalSurface` (`@MainActor`) | `view`, `isRenderingPaused`, `apply(_:)`, `requestImmediateFrame()`, `focus()` | opaque `NSView` for the UI |
| `TerminalProcess`, `TerminalHosting` | `write`, `resize`, `exit`, `foregroundProcess() -> ProcessInfoSnapshot?` (nil while the shell itself is in the foreground), `hasRunningChildren`, `watchForeground(mode:) -> any ForegroundWatching` (`changes`, `noteActivity()`, `setMode(_:)`, `stop()`; `ForegroundWatchMode{active, background}`); `start(_:onOutput:onExit:)`, `stop(_:grace:)` | what the UI depends on instead of `PTYHandle` / `PTYHost` ([[0009-stores-in-kovanui]]) |
| `TerminalAppearance` | font name and size, foreground, background, cursor, selection, 16-colour ANSI palette | value type, `Sendable` |
| `TerminalEngines.makeDefault(scrollbackLines:forCapture:)` | — | factory; callers never name the concrete engine. `forCapture` configures the engine for rendering a window into an image: software drawing and no pause while the window is not visible (a capture may run on a locked screen) |

## Engine Adapters

| Adapter | File | Notes |
|---|---|---|
| `SwiftTermEngine` (internal) | `Engine/SwiftTermEngine.swift` | wraps SwiftTerm's `TerminalView` (emulator + Metal renderer + input). Feeds through `TerminalFeedSender` (thread-safe). Metal is enabled when a GPU device exists, CoreGraphics otherwise (and always CoreGraphics in capture mode, where `suspendsRenderingWhenNotVisible` is also off). `requestImmediateFrame()` marks the frame dirty first, so output parsed while the view was outside a window is drawn when it joins one. Output batches ≤ 256 bytes request an immediate frame. `isRenderingPaused` only stops immediate frames: SwiftTerm draws only while its view is in a visible window, and the UI removes inactive surfaces from the hierarchy. Hiding the view is not used — SwiftTerm does not resume drawing after an unhide that precedes joining a window. `makeDefault(prefersGPU: false)` forces software drawing for image capture. Input and scroll bar ([[sdd#15.3 Terminal yüzeyi]], [[2026-12-09-fix-terminal-option-key-scrollbar]]): `optionAsMetaKey = false` — Option goes to the keyboard layout, which composes the character (⌥4 → `$`, ⌥Q → `@` on a Turkish layout); `optionAsMetaKeyForFunctionalKeys = true` — on keys without text (arrows, Backspace, Delete, Enter, Tab, Esc, function keys, keypad) Option stays Meta, so ⌥← / ⌥→ / ⌥⌫ / ⌥⏎ keep their shell and agent meaning. `scrollerStyle = .legacy` — an `NSScroller` always visible at the right edge that can be dragged (SwiftTerm's default overlay style shows only a faint indicator for 1.5 s while scrolling and cannot be grabbed); the grid narrows by its width (tests: `SurfaceKeyboardTests`). `KovanTerminalView.hitTest` answers `nil` for a point that another view of the window covers (palette, overlay screens, banners), so SwiftTerm leaves the pointer alone there as it does for its find bar — otherwise its I-beam showed over those views' buttons (test: `SurfacePointerTests`). |

Search is the surface's own: SwiftTerm's view answers the standard find actions with a find bar (regular expression, case and whole-word options), so the app only adds the Edit menu items ([[0012-engine-provides-surface]]). Delegate callbacks are mapped to signals in the adapter; OSC 133 is read through SwiftTerm's OSC observer. OSC 52 and link activation are reported only — the adapter never writes the clipboard or opens a URL.

`[PLANNED]`: libghostty adapter only if SwiftTerm misses the targets on target hardware ([[ROADMAP#^f0-term-02]]).

## Terminal Signals

`TerminalSignal` is declared in `KovanCore` ([[0013-shared-types-and-reducer-input]]). The SwiftTerm adapter emits every case below; titles, notification text and clipboard payloads are cut to 4,096 characters (`SignalParsing`).

| Signal case | Escape sequence | Consumers |
|---|---|---|
| `title(String)` | OSC 0 / 2 | tab title, adapters |
| `workingDirectory(URL)` | OSC 7 whose host is empty, `localhost` / loopback or this Mac (`gethostname`, first label too) | inspector, explorer root, git branch, new tab in same directory |
| `remoteWorkingDirectory(host:path:)` | OSC 7 naming another host (a remote shell inside `ssh`) | `SessionRuntime.remoteDirectory` → the remote explorer root; never the local working directory — [[0016-remote-explorer-over-ssh]] |
| `promptStart`, `commandStart` | OSC 133 A / B | state machine (plain shell), command jump |
| `commandExecuted` | OSC 133 C | state machine |
| `commandFinished(exitCode:)` | OSC 133 D | state machine |
| `notification(title:body:)` | OSC 9 / 777 | generic adapter, notifications |
| `progress(state:percent:)` | OSC 9;4 | generic adapter |
| `bell` | BEL | — |
| `hyperlink(URL)` | OSC 8 | UI (⌘+click, scheme allow-list) |
| `clipboardWrite(String)` | OSC 52 | UI (permission, ask by default) |
| `alternateScreen(Bool)` | DEC private modes 47 / 1047 / 1049 (SwiftTerm `bufferActivated`), once per change | UI: `SessionRuntime.isAlternateScreenActive` — the composer is disabled in a shell tab while it is true |

## PTY & Process

| Type | Kind | Notes |
|---|---|---|
| `PTYHost` | actor | `spawn(_:onOutput:onExit:)`, `terminate(_:grace:)` — SIGHUP → SIGTERM → SIGKILL to the child's group and the foreground group, returns after the child is reaped; `terminateAll`, `release` |
| `PTYHandle` | final class, `Sendable` | `write(_:)` (ordered, never blocks the caller), `resize(_:)`, `exit`, `foregroundProcessGroup`, `processID`. Deviation from the design sketch: `write` and `resize` are on the handle, not on the actor, so a keystroke needs no actor hop |
| `PTYExit` | enum | `.exited(code:)`, `.signaled(signal:)` |
| `PTYError` | `LocalizedError` | `.spawnFailed(errno:)` |
| `SpawnSpec` | struct in `KovanCore` | `executable`, `argv0`, `arguments`, `workingDirectory`, `environment`, `initialSize` |
| `LoginShell` | enum | shell from the user database, `argv[0]` = `-<name>` |

- **Spawn:** `forkpty`; everything the child touches is allocated before the fork; the child resets signal dispositions and the signal mask, `chdir`, `execve`, `_exit(127)`. The primary descriptor is `FD_CLOEXEC` and `O_NONBLOCK`.
- **Reading:** a read source on the session's own serial queue (`userInteractive`). Batches up to 64 KiB; during a flood (≥ 1 KiB in the batch, or output within 500 µs of the previous batch) the reader lingers up to 100 µs after `EAGAIN`. Single keystroke echoes are delivered at once.
- **Exit:** the exit path never blocks. An exiting child waits in the kernel until its output has been read, and that reading happens on the same serial queue — a blocking `waitpid` there deadlocks until the kernel gives up (seconds). So the handler drains, calls `waitpid(WNOHANG)`, and retries a millisecond later until the child is reaped; then it drains once more, closes both descriptors and calls `onExit` once. A check right after registration catches a child that ended before the exit source existed. At end-of-file the read source is cancelled — a read source at EOF fires without pause and starves the exit event.
- **Child side held open:** the parent also opens the PTY's child side (`ptsname_r`) and keeps it until the exit is handled, so output written just before exit stays readable.
- **Writing:** a serial queue per session; on `EAGAIN` it polls for writability.

`[PLANNED]`: QoS switch (`userInteractive` ↔ `utility`) with visibility; `ProcessInspector`.

## Environment Variables

`SessionEnvironment.make(inherited:link:appVersion:overrides:)` builds the complete child environment from [[sdd#9.2 Ortam değişkenleri (her oturuma enjekte edilir)]]. It drops `KOVAN_*`, `ITERM_*`, `TERM_SESSION*`, `TERMINFO*` and `TERMCAP*` from the inherited environment; `overrides` (profile isolation directory, secrets read from the Keychain) win and exist only in the returned dictionary. `SessionLink.makeToken()` returns 128 random bits as base64url.

| Variable | Value / source | Injected when |
|---|---|---|
| `TERM`, `COLORTERM` | `xterm-256color`, `truecolor` | always |
| `TERM_PROGRAM`, `TERM_PROGRAM_VERSION` | `Kovan`, app version | always |
| `KOVAN_SESSION_ID` | session UUID | always |
| `KOVAN_TOKEN` | random 128-bit token per session | always |
| `KOVAN_SOCKET` | IPC socket path | always |
| `KOVAN_HOOK` | absolute path of `kovan-hook` | always |
| `CLAUDE_CONFIG_DIR` | profile configuration directory | Claude Code profile |
| `CODEX_HOME` | profile directory | Codex profile |
| `GEMINI_API_KEY`, `GEMINI_MODEL` | Keychain value (child only), default model | Gemini API-key profile |
| `LANG`, `LC_CTYPE` | system; fallback `tr_TR.UTF-8` / `en_US.UTF-8` | always |

## Process Inspector

`Process/` — [[sdd#9.3 Süreç denetleyici (ProcessInspector)]].

| API | Notes |
|---|---|
| `ProcessInspector.snapshot(pid:)` | name and path (`proc_pidpath`, `PROC_PIDTBSDINFO`, falling back to `sysctl(KERN_PROC_PID)` for processes that refuse it), parent pid, arguments (`KERN_PROCARGS2` — for matching only, never logged or stored), working directory (`PROC_PIDVNODEPATHINFO`). A process that exits meanwhile yields nil |
| `foreground(of:)` | the foreground process of a `PTYHandle` (`tcgetpgrp`); when the group leader is gone, a live member of the group under the PTY's root |
| `tree(root:)` | root first, then breadth-first; at most 512 processes, 32 levels |
| `isDescendant(_:of:)` | strict (the root is not its own descendant); walks live parent links and rejects a reused pid by start times |
| `GitBranchReader.branch(at:)` | the git branch of a directory without running `git`: walks up to the first `.git`, follows a worktree's / submodule's `gitdir:` pointer, reads `HEAD` — branch name, or the short commit for a detached `HEAD`; nil outside a repository. The app injects it as `SessionDependencies.gitBranch` — [[sdd#14.4 Kullanım göstergeleri]], [[2026-12-09-fix-window-layout-inspector-oturum-bilgileri]] |
| `ForegroundProcessWatcher` (actor) | `changes: AsyncStream<ProcessInfoSnapshot?>`; `noteActivity()` schedules one scan after 500 ms (active) or 2 s (background); nothing runs while the PTY is quiet; `setMode`, `stop` |

Note: `proc_listchildpids` returns a count of pids, not a byte count.

## Shell Integration

`ShellIntegration.prepare(spec:shell:supportDirectory:) -> SpawnSpec` installs the scripts under `<supportDirectory>/shell-integration/` (atomic writes, only when content differs) and returns the adjusted spec. An unknown shell is returned unchanged. The user's rc files are never edited.

| Shell | How it is loaded |
|---|---|
| zsh | `ZDOTDIR` points at Kovan's stub directory; each stub (`.zshenv`, `.zprofile`, `.zshrc`, `.zlogin`) runs the user's own file with the user's `ZDOTDIR` restored, and `.zshrc` sources `kovan.zsh` last. A previously set `ZDOTDIR` travels as `KOVAN_USER_ZDOTDIR`. `HISTFILE` is corrected so history does not land in Kovan's directory |
| bash | `--rcfile <…>/bash-rcfile.bash`. bash ignores `--rcfile` in a login shell, so for a login session the dash is dropped from `argv[0]`, `-l` is removed and `KOVAN_BASH_LOGIN=1` makes the rcfile read `/etc/profile` and the first of `~/.bash_profile`, `~/.bash_login`, `~/.profile` itself. Invocations with `-c`, `--posix`, `--norc`, `--noprofile`, `--rcfile` are left alone |
| fish | `XDG_DATA_DIRS` gets `<…>/xdg` first, with `fish/vendor_conf.d/kovan.fish`; the script removes the entry again after loading |

Each script emits OSC 7 (`file://host/path`, percent-encoded) at every prompt, OSC 133 `A` / `B` / `C` / `D;<status>`, and an OSC 2 title (directory at the prompt, the command while it runs). It is inert unless `TERM_PROGRAM=Kovan` on an interactive terminal (`KOVAN_SHELL_INTEGRATION=0` switches it off), idempotent, keeps `$?`, and chains the user's `precmd` / `preexec` functions, `PROMPT_COMMAND` and DEBUG trap.

## Emulation Coverage

None yet. `[PLANNED]` scope from [[sdd#9.5 Emülasyon kapsamı]]:

| Sequence / mode | Phase |
|---|---|
| xterm / VT220 basics; DEC 1049, 2004, 1000 / 1002 / 1006, 2026; DECSCUSR | 1 |
| OSC 0 / 2 / 4 / 7 / 8 / 9 / 10 / 11 / 12 / 52 / 133 / 777, OSC 9;4 | 1 |
| Kitty keyboard protocol | 2 |
| Sixel / Kitty graphics | 3 |

## Performance

No performance tests yet. Spike measurements (2026-12-08, Apple M4 Pro, SwiftTerm 1.99.6, throwaway harness): [[2026-12-08-feat-f0-term-01-swiftterm-spike]]. `[PLANNED]` targets from [[sdd#4.2 Fonksiyonel olmayan gereksinimler]]; signposts from [[sdd#17. Performans ve Apple Silicon optimizasyonu]]:

| Measure | Target (NFR) | Last measured |
|---|---|---|
| Keystroke → glyph (`keystroke→present`) | p95 < 8 ms (NFR-01) | spike, 120 Hz: p95 1.1–2.9 ms typing; 9.2 ms on fast repeats, 1.3 ms with immediate frame |
| Cold start | < 400 ms (NFR-02) | app, release, M4 Pro, warm launches: launch → first shell prompt median 250 ms (245–258) with every feature of 2026-12-09 in; 239 ms earlier the same day. A cold start after a reboot is unmeasured — `scripts/measure-nfr.sh` |
| New tab (`spawn`) | < 60 ms (NFR-03) | app, release, M4 Pro: request → running process median 25.3 ms, p95 56 ms (n = 50, ten tabs per launch); the first tab of a launch ≈ 55–65 ms. With forty tabs in one group the fortieth takes ≈ 50 ms (it was ≈ 80 ms while the sidebar rebuilt every row for each new tab — [[2026-12-09-perf-sidebar-artimli-guncelleme]]). Signpost `spawn` (`app.kovan` / `session`) |
| Scale | 50 sessions, 10 active at 120 fps (NFR-04) | — |
| Idle session memory, 10,000 scrollback lines | < 25 MB (NFR-05) | app, release, M4 Pro: 12–13 MB of resident memory per additional idle shell tab (118 MB with 1 session, 248 MB with 11, scrollback filled); spike: ≈ 11 MB (engine buffers only) |
| `cat` 100 MB (`feed`) | < 1.5 s on base M2 (NFR-06) | spike, M4 Pro: ASCII 0.68–0.70 s · coloured 0.93–1.09 s · UTF-8 1.11–1.20 s |
| Invisible tabs | no render, idle CPU ≈ 0 % (NFR-07) | spike: visible 0.20 % · miniaturized 0.005 %, 0 frames |

## Quality Gate

Defaults until the sub-project is scaffolded:

```bash
swift format lint --strict --recursive Packages/KovanTerminal
swiftlint lint --strict Packages/KovanTerminal
swift test --package-path Packages/KovanTerminal
# ONLY if Resources/shell-integration changed:
zsh -n Resources/shell-integration/kovan.zsh
bash -n Resources/shell-integration/kovan.bash
fish --no-execute Resources/shell-integration/kovan.fish    # if fish is installed
! grep -rln "import SwiftTerm" App Packages --include=*.swift | grep -v "^Packages/KovanTerminal/"
# Performance gate (hot-path changes): command recorded here once Tests/Perf exists.
```

## Known Issues / Gotchas

- [ ] [REVIEW NEEDED] `kovan.fish` has never been run: fish is not installed on the development machine. It was written for fish 3.x.
- [ ] [REVIEW NEEDED] The bash 5.1+ array form of `PROMPT_COMMAND` is implemented but untested (macOS ships bash 3.2). With the rcfile approach `shopt login_shell` reports off in a login session.
- [ ] [REVIEW NEEDED] Not handled: a zsh user whose `.zshenv` sets `NO_RCS`, and `exec zsh` / `exec bash` inside a session — the integration is not loaded again.
- [x] The app prepares shell integration for shell tabs and the store watches the foreground process through `TerminalProcess.watchForeground` — [[2026-12-09-feat-on-plan-sureci-ve-alternatif-ekran]].
- [ ] [REVIEW NEEDED] The alternate-screen signal was verified with fed escape sequences, not with vim / less in a live window. `hasRunningChildren` is not used by the UI yet (close warning).

- [x] Q5: SwiftTerm's Metal back end meets NFR-01 / NFR-06 on the test machine — [[0002-terminal-engine-abstraction#Doğrulama sonucu (F0-TERM-01)]].
- [ ] [REVIEW NEEDED] NFR-06 is defined for a base M2; the spike ran on an M4 Pro. Coloured and UTF-8 workloads may come close to 1.5 s on the target machine — verify there.
- [ ] [REVIEW NEEDED] NFR-01 has no defined end point (frame completed on the GPU vs glyph on glass); the spike measured GPU completion. One 120 Hz run showed p95 15.5 ms and was not reproducible — [[2026-12-08-feat-f0-term-01-swiftterm-spike]].
- [ ] [REVIEW NEEDED] NFR-04 (50 sessions, 10 active at 120 fps) is unmeasured; it needs the multi-session skeleton.
- [ ] [REVIEW NEEDED] libghostty's API is not stable; building it as an XCFramework is unproven — spike deferred, [[ROADMAP#^f0-term-02]].
- [x] `TerminalEngine` isolation: `feed([UInt8])` is callable from any thread, the surface is `@MainActor` — [[0012-engine-provides-surface]].
- [x] The Metal renderer lives in the engine adapter; `TerminalSurfaceView` only hosts the engine's surface — [[0012-engine-provides-surface]].
- [x] `GridSnapshot` (text rows), `TerminalSize`, `ProgressState`, `ProcessInfoSnapshot` are defined; `KeyInput` is gone with `encodeKey` ([[0012-engine-provides-surface]]).
- [ ] [REVIEW NEEDED] Option is never Meta on keys that type text: users who rely on ⌥b / ⌥f / ⌥x as Meta (Emacs, zsh word bindings) get the layout's character instead — a "Use Option as Meta" setting is not offered yet ([[2026-12-09-fix-terminal-option-key-scrollbar]]).
- [ ] [REVIEW NEEDED] Session QoS does not follow visibility yet: every session's IO queue is `userInteractive`.
- [ ] [REVIEW NEEDED] Xcode asks for an interactive trust decision for SwiftTerm's build plug-in; unattended builds use SwiftPM — [[0014-swiftpm-app-build]].
