# Contributing to Kovan

Thank you for helping. Kovan is pre-1.0, so please open an issue to discuss a larger change before you start
on it.

## Developer Certificate of Origin

Kovan uses the [Developer Certificate of Origin 1.1](https://developercertificate.org) instead of a contributor
licence agreement. By adding a sign-off to a commit you certify that you wrote the change or otherwise have the
right to submit it under the project's licence (Apache 2.0):

```
Signed-off-by: Your Name <you@example.com>
```

`git commit -s` adds it. Every commit in a pull request needs a sign-off from its author; a check verifies this.
If you used tools to help write a change, you — the person submitting it — are the one who signs off and
answers for it.

## Building and testing

Requirements: macOS 14 or later on Apple Silicon, Xcode 27.2 (Swift 6.4).

```bash
swift build --product Kovan     # build the app's executable
scripts/make-app.sh             # assemble an ad hoc signed build/Kovan.app
scripts/gate.sh                 # the full quality gate: formatting, lint, all tests, app build, vault links
```

A pull request is ready when `scripts/gate.sh` passes. The gate runs `swift format lint --strict` and
`swiftlint lint --strict`; `swift format format --in-place <files>` fixes most formatting findings.

Tests must never touch your real agent configuration (`~/.claude`, `~/.codex`, …), your login Keychain or
Kovan's data directory — use temporary directories, as the existing tests do.

## Conventions

- **Language.** Code, identifiers and comments in English. User-visible text goes through the String Catalog
  (`Localizable.xcstrings`) in English and Turkish.
- **Swift 6** with strict concurrency: stores are `@MainActor @Observable`, side effects live in actors.
- **Package boundaries.** `KovanCore` imports no UI framework; the UI never depends on a concrete terminal
  engine; `kovan-hook` depends only on the IPC message schema.
- **Commits** follow [Conventional Commits](https://www.conventionalcommits.org): `type(scope): summary`, for
  example `fix(terminal): …` or `feat(accounts): …`.
- **Design first.** Changes to the domain model, the database schema, the IPC message schema, the adapter or
  terminal engine contracts, or the session state machine are written down in the design document
  (`kovan-vault/sdd.md`) or an architecture decision record (`kovan-vault/adr/`) before the code changes.
  A new third-party dependency needs a decision record that names its licence; it must be compatible with
  Apache 2.0.

## Where things are

| Path | Contents |
|---|---|
| `App/` | the macOS app target (composition root, menus) |
| `Packages/` | `KovanCore`, `KovanPersistence`, `KovanSecurity`, `KovanTerminal`, `KovanAgents`, `KovanIPC`, `KovanUI` |
| `Tools/kovan-hook/` | the helper the agent CLIs call as a hook |
| `scripts/` | build, release and quality scripts |
| `kovan-vault/` | design document, decisions, roadmap and maps (an Obsidian vault, mostly in Turkish) |
| `Design/` | visual mockups and the design system |
