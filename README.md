# Kovan

**Your coding agents. Your accounts. One terminal.**

Kovan is an open-source native macOS terminal for running Claude Code and Codex CLI across projects, accounts and
models. See which agent is working, which account it uses and which session needs your attention.

[Download for macOS](../../releases/latest) · [Website](https://ulascanerturk.github.io/projeler/kovan/) ·
[Report an issue](../../issues)

**Apple Silicon · macOS 14+ · Apache-2.0**

> [!WARNING]
> **Pre-1.0.** Kovan is under active development. Signed and notarized releases are available, but expect rough
> edges, breaking changes between 0.x versions and features that are still being verified with real agent CLIs.

Kovan is a terminal emulator for Apple Silicon Macs. On top of an ordinary terminal it adds what you need when
many agent sessions run at once:

- **A tree of tab groups.** Terminals live in a folder-like vertical tree; a group is usually a project.
- **Who runs where.** Every session shows its provider, model and account; accounts get a coloured badge.
- **Status at a glance.** Running, waiting for approval, done or idle — on the tab, the group header and the
  status bar, with macOS notifications.
- **Purpose icons.** Kovan guesses what a session is doing (code, tests, review, debugging, deployment…) and
  shows it as the tab icon.
- **Accounts and models.** Account profiles keep each agent's configuration separate; ⌘K switches between
  terminals, models and accounts from the keyboard.
- **Inspector.** Session details, context window usage, a side assistant and a file explorer of the terminal's
  directory (also over `ssh`, after you allow it).
- **Split panes and changes.** Split a tab into up to six panes; the Changes pane shows the git diff of the
  working directory next to the terminal, and comments on its lines go to the agent as one prompt.
- **The `kovan` command.** Scripts and agents inside a Kovan terminal can open a tab or pane, send a notification
  and set the tab's purpose — only for their own session. `kovan mcp` offers the same as MCP tools.
- **Browser pane.** ⌥⌘B opens a browser next to the terminal; links clicked in a terminal open there. With
  `kovan browser` an agent can open, read and drive a page your dev server serves from this Mac.
- **Worktrees.** Open an agent in a new git worktree beside the repository; project scripts run only after you
  approved them.
- **Device panes.** An Android emulator started from ⌘K runs without a window and shows in a pane you can click
  and type on. The same for an iOS simulator is experimental and off by default.
- **Account limits.** The session and weekly limits your CLIs report, per account, as bars.
- **Remote machines.** Save the machines you reach over SSH as profiles and connect from ⌘K; a profile can
  connect when Kovan starts and reconnect after the connection drops. The tab runs your own `ssh`, and Kovan
  stores no password.
- **Find.** ⌘F searches the tab in front — a terminal's output or a file open in the editor — wherever the
  keyboard is.
- **Local models (experimental).** An account profile can use Ollama or LM Studio on this Mac instead of a cloud
  account.
- **Assistant autopilot (experimental).** Off by default. When you turn it on and give the side assistant an
  instruction, it reads every terminal, answers the approvals your agents wait for and types prompts into them;
  every action is listed in its conversation.

Kovan never hosts or calls a model itself. It runs the agents' own command-line tools and reads their state from
the tools' official hooks.

## Requirements

- macOS 14 (Sonoma) or later on Apple Silicon.
- The agent CLIs you want to use, installed and on your `PATH`. Supported today: **Claude Code** and **Codex
  CLI**. Gemini CLI is planned.

## Install

With [Homebrew](https://brew.sh):

```sh
brew install --cask ulascanerturk/kovan/kovan
```

The full name trusts this cask only (Homebrew's [tap trust](https://docs.brew.sh/Tap-Trust)). To use the short
name, tap and trust it first:

```sh
brew tap ulascanerturk/kovan
brew trust --cask ulascanerturk/kovan/kovan
brew install --cask kovan
```

Or download the signed and notarized DMG from the [Releases](../../releases) page and drag Kovan to
Applications.

Kovan updates itself (Sparkle); it asks once, on the second launch, whether to check automatically. Betas are
opt-in from the Kovan menu.

To uninstall, first remove your profiles in Accounts… (see below) so that Kovan takes its hooks out of your agent
CLIs, then delete the app or run `brew uninstall --cask kovan`. `--zap` also removes Kovan's settings and data,
but keeps `~/.kovan` (your agent accounts' directories) and Kovan's Keychain items.

## Build from source

Kovan builds with Swift Package Manager (Xcode 27.2, Swift 6.4):

```bash
swift build --product Kovan          # the app's executable
scripts/make-app.sh                  # an ad hoc signed build/Kovan.app for local use
open build/Kovan.app
```

`Kovan.xcodeproj` builds the same sources for development; Xcode asks once to trust the SwiftTerm build plug-in.
`scripts/gate.sh` runs the whole quality gate (formatting, lint, all tests, the app build).

## What Kovan changes in your agent CLIs

To know what an agent is doing, Kovan installs **hooks** into the configuration of the account profiles you
create in Kovan (Kovan menu → Accounts…, ⌘,). Nothing is written before you have seen the exact change and
approved it.

| CLI | File | What is added |
|---|---|---|
| Claude Code | `settings.json` in the profile's `CLAUDE_CONFIG_DIR` | hook entries for ten events (session start and end, prompts, tool use, permission requests, notifications, stop) and a status line that chains your own status line command |
| Codex CLI | `hooks.json` in the profile's `CODEX_HOME` | hook entries for eight events |

- Every hook runs `"${KOVAN_HOOK:-true}" <cli> <event>`. Outside Kovan the variable is unset and the command is
  just `true`: no output, no effect, exit status 0.
- Your existing hooks, keys and status line are kept. Kovan's entries are recognised by `KOVAN_HOOK` and only
  those are ever changed or removed.
- Writes are atomic. Before the first change Kovan keeps a copy of your file next to it
  (`settings.json.kovan-backup`, `hooks.json.kovan-backup`).
- Profiles are isolated: each one has its own configuration directory. A profile linked to an existing account
  uses that account's directory and Kovan never deletes it.

**Tools at launch.** An agent you start from Kovan is also given Kovan's own tools (`kovan mcp`) as a launch
argument — `--mcp-config` for Claude Code, `-c mcp_servers.kovan.…` for Codex. Nothing is written into the CLI's
configuration, and a box in the account profile turns it off. Two more boxes, off by default, add the
third-party servers MobileBuildMCP and mobile-mcp the same way; your CLI then fetches and runs them with `npx`
at the start of each session, with their telemetry switched off.

**Removing the hooks.** Remove the profile in Accounts…: Kovan uninstalls its hooks and restores your status
line; the profile's directory is deleted only if Kovan created it and you tick the box. To undo by hand, delete
the entries whose command contains `KOVAN_HOOK`, or put the `.kovan-backup` copy back.

## Privacy

- Kovan sends no telemetry and stores no prompts. API keys live in the macOS Keychain and reach only the agent
  process you start.
- The side assistant runs the CLI of an account you choose. What it reads — the tab in front while *Context* is
  on, every terminal while *Autopilot* is on — goes to that account's provider through the CLI, with key and
  token shapes masked first (a safety net, not a guarantee). Kovan stores none of it.
- Autopilot acts on your behalf: it can approve what an agent asks for and type into agents. Text shown in a
  terminal can mislead it. It is off until you turn it on, and off again each time Kovan starts.
- The device panes show a screen and forget it: pictures of an emulator or a simulator are never stored. The
  experimental iOS simulator pane uses parts of your Xcode that Apple does not document; a separate helper
  process inside Kovan loads them, and a new Xcode version can stop it from working.
- The diagnostic bundle (Help menu) is a text you create and read yourself; Kovan sends it nowhere.
- A remote machine profile holds a name, the machine, a user, a port, the path of a key file and what to start
  there — never a password, a key or its passphrase; when `ssh` needs one it asks in the tab. The connection is
  made by your own `ssh` in that tab, not by Kovan: when you pick the profile, when Kovan starts if you ticked
  "connect at launch", and — if you ticked "reconnect" — up to five times after `ssh` reports a connection
  error, which you can stop in the tab. Kovan reads `~/.ssh/config` only for the `Host` names it offers as
  profiles and never writes to it.
- Kovan makes five kinds of network connection of its own, each only when you ask for it:
  - **Update checks** (Sparkle) — Kovan asks before checking automatically; you can turn them off in the Kovan
    menu.
  - **The remote file explorer** — when a terminal is connected over `ssh`, Kovan lists the remote directory
    only after you allow it, with short read-only `ssh` connections that never ask for a password.
  - **Local model servers** — for a local model profile, Kovan asks the Ollama or LM Studio server on this Mac
    for its model list; only loopback addresses are allowed.
  - **Open pull requests** — off by default; when you turn it on, the sidebar asks your own `gh` for the open
    pull request of each session's branch.
  - **The browser pane** — it loads the pages you open in it, like any browser. Its cookies and storage are
    kept in memory per session and never written to disk; sites without `https` load only from this Mac.

## Documentation

This README, [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md) are the public documentation; the
design notes and the roadmap are kept by the maintainer and are not part of this repository. The interface is
available in English and Turkish.

The mockups in [`Design/`](Design/) open in a browser from a local server, for example
`python3 -m http.server -d Design` and then `http://localhost:8000/main-window/Main.dc.html`.

## Contributing

Contributions are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md). Commits must be signed off under the
[Developer Certificate of Origin](https://developercertificate.org). Report security issues privately as
described in [SECURITY.md](SECURITY.md).

## License

Kovan is licensed under the [Apache License 2.0](LICENSE). Third-party components and their licences are listed
in [NOTICE](NOTICE).

The name "Kovan", its logo and its app icon are not covered by the licence. If you distribute a modified version,
please give it a different name and icon.

---

**Türkçe.** Kodlama ajanların, hesapların ve projelerin tek terminalde. Kovan, Claude Code ve Codex CLI
oturumlarını farklı proje, hesap ve modellerle yöneten açık kaynak, yerel bir macOS terminalidir. Arayüz Türkçe
ve İngilizcedir. Proje 1.0 öncesidir; tanıtım sayfası: <https://ulascanerturk.github.io/projeler/kovan/>.
