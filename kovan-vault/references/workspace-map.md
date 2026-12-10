---
title: Workspace Map — Xcode Project, CI & Distribution
type: map
project: workspace
domains: [security]
status: scaffolded
updated: 2026-12-11
source_commit: 1cc3e2e
description: Repository root inventory — actual top-level layout, planned Xcode project and package graph, root configuration, CI, signing and distribution, Sparkle updates, performance harness, the Obsidian vault and the AI agent tooling.
aliases: [Çalışma alanı haritası, Depo haritası]
tags: [type/map, project/workspace]
related: ["[[methodology]]", "[[project-overview]]", "[[HOME]]"]
---
# Workspace Map — Xcode Project, CI & Distribution

> [!info] Bakım
> Updated after every change in `Kovan.xcodeproj/**`, `.github/**`,
> `.swiftlint.yml`, `.swift-format`, `.gitignore`, `Tests/Perf/**` or `scripts/**`. Do not edit
> manually without updating this map. Status: SCAFFOLDED — skeleton created by [[ROADMAP#^f1-ops-01]]; no feature code yet.

Standards: [[methodology#Workspace, CI & Distribution Standards]].

## Repository Layout

Actual tree:

```
kovan-terminal/
├── .gitattributes                    the vendored Monaco is `linguist-vendored -diff`
├── README.md, LICENSE, NOTICE        project introduction (English), Apache-2.0 text, copyright and third-party list — [[0017-apache-license-dco]]
├── CONTRIBUTING.md, SECURITY.md      DCO sign-off, build and conventions; private vulnerability reporting
├── .github/                          workflows (`build-test.yml`, `release.yml`), issue templates (bug, feature; blank issues off), pull request template
├── kovan-vault/                      this vault
├── Kovan.xcodeproj/                  one app target, `Kovan`
├── Package.swift                     root package: builds `App/` as the `Kovan` executable ([[0014-swiftpm-app-build]])
├── App/                              app target sources (file-system-synchronized group)
├── Packages/                         KovanCore, KovanPersistence, KovanSecurity, KovanTerminal, KovanIPC, KovanAgents, KovanUI
├── Tools/kovan-hook/                 helper binary (SwiftPM executable)
├── Spikes/f0-term-01-swiftterm/      throwaway measurement harness (SwiftTerm 1.99.6) — outside the quality gates
├── Design/                           design system export (`design-system/`, source of truth) and three design-canvas exports — see [[ui-design]]
├── AppTests/                         tests of the app target (`KovanAppTests` in the root `Package.swift`)
├── scripts/gate.sh                   the whole-tree quality gate in one command (format, lint, all tests, app build, isolation rules, the Xcode project embedding `kovan-hook`, shell syntax, the Homebrew cask's Ruby syntax, the public export tools, vault links — with `--ignore-missing` for work log notes when the copy has none; `--e2e` adds the agent check); exits non-zero at the first failing step
├── scripts/vault.py                  the vault helper (stdlib): home, context, section, outline, backlinks, search, todos, check (`--ignore-missing REGEX` for a vault copy that leaves notes out)
├── scripts/export-public.py          builds the public repository as a deterministic filtered export into `build/public.git` (identity, sign-off, message rules, excluded paths from `scripts/public-export.private.json`, which is never exported) — [[0018-public-repository-export]]
├── scripts/audit-history.py          audits a whole history (secrets, personal e-mails and home paths; with `--public`: excluded paths, identity, sign-off, message rules); masked output; allow list `scripts/audit-history.allow` — [[public-export]]
├── scripts/test-public-export.sh     tests both tools on a throwaway repository with seeded problems
├── scripts/make-app.sh               builds with SwiftPM and assembles an ad-hoc signed `build/Kovan.app` (version and build number from `Kovan.xcodeproj`; `Contents/Resources/Acknowledgements.txt` with the licences of SwiftTerm, GRDB, Inter, JetBrains Mono, Sparkle, the Monaco Editor with its third-party notices, markdown-it and DOMPurify)
├── scripts/appcast.sh                Sparkle's pinned release tools (checksum verified, `--fetch-tools`) and the EdDSA-signed appcast for a directory of DMGs; embeds each version's notes from `packaging/release-notes/<version>.md` (`--embed-release-notes`; stops when one is missing unless `--no-release-notes`); refuses an appcast with an unsigned update — [[0020-sparkle-updates]]
├── packaging/homebrew/kovan.rb       the Homebrew cask, copied to the tap `ulascanerturk/homebrew-kovan` for each release
├── packaging/release-notes/<v>.md    each version's release notes (English Markdown): embedded in the appcast for Sparkle's update window and the body of the GitHub Release; `scripts/release.sh` (dry run too) stops without the file of `MARKETING_VERSION`
├── scripts/cask.sh                   writes a released DMG's version and SHA-256 into the cask (refuses a pre-release or a checksum mismatch); `--tap DIR` copies it to a tap checkout
├── scripts/update-monaco.sh          vendors the editor tab's web code (pinned npm versions + SHA-512 integrity): Monaco into `EditorWeb/monaco/` (`min/vs` without `nls/lang`, LICENSE, ThirdPartyNotices) and markdown-it + DOMPurify into `EditorWeb/vendor/` with their licences; the only way they are refreshed — the build never downloads them — [[0021-monaco-editor-tab]]
├── scripts/update-feed.json          the update feed URL and EdDSA public key baked into the app (not secret; empty → no updater)
├── scripts/adhoc.entitlements        library validation relaxed for ad hoc builds only (an ad hoc app cannot load ad hoc Sparkle otherwise)
├── scripts/release.sh                the distributed build: `make-app.sh` bundle → Developer ID signature inside out (Hardened Runtime, secure timestamp) → notarized and stapled app → signed, notarized, stapled DMG → verification; `--dry-run` runs the chain ad hoc without credentials — [[0019-release-from-swiftpm-build]], [[release-signing]]
├── scripts/e2e-agent.sh              end-to-end check of hook → bridge → store → SQLite with a stand-in `claude` script, in a temporary directory (eight scenarios: profile tab, hand-started agent, 3 groups × 3 tabs with two accounts, approval decision, Codex, linked account, side assistant — 7b with the terminal as context, hook fixture recording)
├── scripts/measure-nfr.sh            launch → first prompt (NFR-02), new tab (NFR-03) and memory per idle session (NFR-05) on the release build
├── scripts/record-hook-fixtures.sh   records a real agent CLI's hook payloads through scripts/hook-recorder.sh (KOVAN_HOOK stand-in) and scrubs them into contract fixtures with scripts/scrub-hook-fixtures.py — run by the lead only ([[record-hook-fixtures]], [[domain-agent-adapters]])
├── .github/workflows/build-test.yml  CI
├── .swift-format, .swiftlint.yml     formatter and linter configuration
└── .gitignore
```

Areas:

| Folder | Contents | Area | Status |
|---|---|---|---|
| `Kovan.xcodeproj` | app project | workspace | exists |
| `App/` | `@main`, AppDelegate, window controllers, entitlements | app | skeleton |
| `Packages/KovanUI/` | SwiftUI views, design tokens, palette; stores and application services ([[0009-stores-in-kovanui]]) | app | skeleton |
| `Packages/KovanCore/`, `KovanPersistence/`, `KovanSecurity/` | domain, persistence, security | core | skeleton |
| `Packages/KovanTerminal/` | engine, PTY, process inspector | terminal | skeleton |
| `Packages/KovanAgents/`, `Packages/KovanIPC/` | adapters, event bridge | integration | skeleton |
| `Tools/kovan-hook/` | helper binary | integration | skeleton (exits 0, forwards nothing yet) |
| `Tools/kovan-cli/` | optional `kovan` CLI | integration | [PLANNED] |
| `Resources/shell-integration/`, `Resources/terminfo/` | shell scripts, terminfo | terminal | [PLANNED] |
| `Resources/models.json` | bundled model catalog | integration | [PLANNED] |
| `Tests/Fixtures/hooks/` | recorded hook payloads | integration | [PLANNED] |
| `Tests/Perf/` | performance tests | workspace | [PLANNED] |

The original design's `Docs/` folder (`Docs/adr/`, `Docs/SDD.md`) is replaced by this vault — [[0011-docs-in-vault]]. The original design document at the repository root was removed; [[sdd]] is the only copy.

## Xcode Project

`Kovan.xcodeproj` — written by hand, `objectVersion = 77`.

| Item | Value |
|---|---|
| Targets | `Kovan` (macOS application); `kovan-hook` (command-line tool: sources `Tools/kovan-hook/Sources/kovan-hook` as a synchronized folder, package product `KovanIPCWire`, `-O` whole module in both configurations, `-Xlinker -dead_strip_dylibs`, ad hoc signed with the Hardened Runtime) |
| Scheme | `Kovan` (auto-generated, not shared); Xcode also lists one scheme per local package |
| Sources | `App/` as a file-system-synchronized root group — files added to the folder join the target without a project edit |
| Packages | the seven local packages as `XCLocalSwiftPackageReference`, all linked into the app (composition root) |
| Bundle identifier | `app.kovan` |
| Deployment / arch | macOS 14.0, `ARCHS = arm64` |
| Swift | `SWIFT_VERSION = 6.0` (strict concurrency); Release: `-O`, whole module, `LLVM_LTO = YES_THIN` |
| Signing | ad-hoc (`CODE_SIGN_IDENTITY = "-"`) for development, Hardened Runtime on, App Sandbox off, `App/Kovan.entitlements` (empty); the distributed app is signed by `scripts/release.sh`, not by the project — [[0019-release-from-swiftpm-build]] |
| Info.plist | generated (`GENERATE_INFOPLIST_FILE`), keys through `INFOPLIST_KEY_*` build settings |
| App icon | `App/Assets.xcassets/AppIcon.appiconset` (from `Design/design-system/assets/App Icons/`), `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`; the root `Package.swift` excludes `Assets.xcassets` from the SwiftPM target |
| Version | `MARKETING_VERSION = 0.1.0`, `CURRENT_PROJECT_VERSION = 2` — the single source: `scripts/make-app.sh` and `scripts/release.sh` read them (one value each across configurations) |
| Build phases | Sources, Frameworks, Resources, "Embed Helpers" (copy phase into `Contents/Helpers`, code sign on copy; the app target depends on `kovan-hook`), "Refresh Bundle Date" — a run script (`alwaysOutOfDate`) that renews `Kovan.app`'s modification date on every build so the Dock picks up a changed app icon. The script sandbox (`ENABLE_USER_SCRIPT_SANDBOXING = YES`) allows writing only declared outputs and Xcode refuses the bundle itself as one ("Multiple commands produce"), so it creates and removes the declared file `$(TARGET_BUILD_DIR)/$(WRAPPER_NAME)/.kovan-bundle-date` — which changes the bundle directory's date and leaves nothing for code signing — and writes `$(DERIVED_FILE_DIR)/bundle-date.stamp` |

**Local app bundle without Xcode:** `scripts/make-app.sh [debug|release] [output]` builds the `Kovan` product and `kovan-hook`, copies the executable to `Contents/MacOS`, each package's resource bundle to `Contents/Resources` (where SwiftPM's `Bundle.module` looks), the hook to `Contents/Helpers`, builds `Contents/Resources/AppIcon.icns` from the app icon set with `iconutil`, writes an Info.plist (`app.kovan`, en + tr, `CFBundleIconFile` / `CFBundleIconName` = `AppIcon`) and signs ad hoc with the Hardened Runtime. Output: `build/Kovan.app` (git-ignored). Not notarized, not for distribution.

Building this project needs SwiftTerm's build plug-in trusted once in Xcode ("Trust & Enable"); until then `xcodebuild` stops at plug-in validation and unattended builds use the root package — [[0014-swiftpm-app-build]].

`kovan-hook` is embedded at `Kovan.app/Contents/Helpers/kovan-hook` ([[sdd#11.1 Tasarım ilkeleri]]) since [[2026-12-09-fix-repo-xcode-embed-kovan-hook]]; before that an Xcode build had no helper, so no session got a bridge link and every hook stayed silent. `scripts/gate.sh` checks that the project still embeds it.

`[PLANNED]`: a UI test target.

## Package Graph

Every `Package.swift` declares exactly the edges of [[sdd#20.2 Bağımlılık kuralları]] as local path dependencies (`swift-tools-version: 6.2`, language mode 6, macOS 14). Third-party: SwiftTerm `1.99.6` (exact) in `KovanTerminal`; GRDB.swift `7.12.1` (exact) in `KovanPersistence`. The root `Package.swift` links all seven packages into the `Kovan` executable, like the Xcode target.

| Package | Depends on |
|---|---|
| `App` | all packages (composition root) |
| `KovanUI` | `KovanCore`, `KovanAgents` (protocols only), `KovanTerminal` (protocols only) — holds the stores; must not import `KovanPersistence`, `KovanSecurity`, `KovanIPC` ([[0009-stores-in-kovanui]]) |
| `KovanAgents` | `KovanCore` |
| `KovanIPC` | `KovanCore` |
| `KovanTerminal` | `KovanCore` |
| `KovanPersistence` | `KovanCore` |
| `kovan-hook` | `KovanIPC` (message schema only) |
| `KovanCore` | nothing (no Apple UI framework; builds on Linux) |

Third-party dependencies named by the design: GRDB.swift, SwiftTerm, Sparkle 2, swift-snapshot-testing; libghostty as a candidate. SwiftTerm 1.99.6 (used by the spike) needs `swift-tools-version: 6.2` and resolves `swift-argument-parser` and `swift-png` transitively — [[0012-engine-provides-surface]].

## Root Configuration

| File | Purpose | Status |
|---|---|---|
| `.gitignore` | OS files, secrets, signing / notarization / Sparkle keys (`*.p12`, `*.p8`, `*.cer`, provisioning profiles, keychains, `*ed25519*`, `sparkle_private_key*`), build output, Obsidian UI state, local tool state; keeps `Design/**/vendor/` and `Packages/KovanUI/Sources/KovanUI/EditorWeb/vendor/` (the editor's Markdown libraries) | exists |
| `LICENSE`, `NOTICE` | Apache-2.0 (official text, unchanged); copyright "Ulaşcan Ertürk", the name and logo excluded, third-party components (SwiftTerm, GRDB, Sparkle — MIT; bundled Monaco Editor and markdown-it — MIT, DOMPurify — Apache-2.0; Inter, JetBrains Mono — OFL; in `Design/`: React — MIT, Google Fonts — OFL) | exists |
| `README.md`, `CONTRIBUTING.md`, `SECURITY.md` | English; README covers status (pre-1.0), build, what the hooks change and how to remove them, privacy, licence and trademark note | exists |
| `.swift-format` | swift-format rules: toolchain defaults with 4-space indentation, 120 columns, `AllPublicDeclarationsHaveDocumentation` on | exists |
| `.swiftlint.yml` | SwiftLint rules: lints `App`, `Packages`, `Tools` (not `Spikes`); `opening_brace`, `trailing_comma` and `todo` off because swift-format owns formatting; thresholds — line 120, function body 60, type body 400, file 600, complexity 15 | exists |

## CI / CD

`.github/workflows/build-test.yml` (pull requests and pushes to `main`) on the public repository `ulascanerturk/kovan` (opened 2026-12-10). Every macOS job runs on GitHub's `xcode-27` image and selects `/Applications/Xcode_27.2.app` (build 27B52, the local toolchain): Xcode 26's SwiftPM copies `Localizable.xcstrings` uncompiled, so every localized string fell back to its key in the first run. `.github/actionlint.yaml` lists the `xcode-27` label, which actionlint does not know yet.

| Job | Contents |
|---|---|
| `lint` | `swift format lint --strict`, `swiftlint lint --strict` |
| `packages` | `swift test` for each of the seven packages (matrix) |
| `isolation` | `KovanCore` imports no UI framework; `import SwiftTerm` only inside `KovanTerminal`; `kovan-hook` prints nothing and exits 0 outside a Kovan session |
| `app` | `xcodebuild -list`, `swift build --product Kovan` ([[0014-swiftpm-app-build]]) |
| `dco` | pull requests only, Ubuntu: every non-merge commit carries `Signed-off-by` of its author ([[0017-apache-license-dco]]) |
| `release-dry-run` | `scripts/release.sh --dry-run`: bundle (with Sparkle), ad hoc signature, DMG, mount, verify and start the app (demo snapshot) — the release chain on every pull request |

`.github/workflows/release.yml` (tag `v*` or by hand; first run `v0.1.0`, 2026-12-10, green end to end): pinned Xcode 27.2 on `xcode-27`; the Developer ID `.p12` and the App Store Connect API key go from secrets into a temporary keychain (deleted at the end, always); `scripts/release.sh`; the DMG and its SHA-256 as an artifact — [[release-signing]].

`[PLANNED]` from [[sdd#21.6 CI]]:

| Job group | Trigger | Contents |
|---|---|---|
| UI tests | pull request | critical UI flows (XCUITest) |
| Nightly | schedule | performance; CLI-drift job that installs the latest agent CLIs and re-records fixtures ([[sdd#21.3 Adaptör sözleşme testleri]]) |
| Release | tag `v*` | signing, notarization, DMG and the Sparkle appcast with the version's release notes (`release.yml`); artefacts uploaded, publishing by hand — [[release-signing#2. Sürüm]] |

## Signing & Distribution

Implemented by `scripts/release.sh` ([[0019-release-from-swiftpm-build]], [[release-signing]]); the first real signature and notarization wait for the lead's credentials. From [[sdd#22. Derleme, dağıtım ve güncelleme]] and [[sdd#18.1 Platform]]:

| Step | Decision |
|---|---|
| Runtime | Hardened Runtime on, no JIT, library validation on; App Sandbox off |
| Signing | Developer ID Application, inside out: Sparkle's `Installer.xpc`, `Downloader.xpc` (entitlements kept), `Autoupdate`, `Updater.app` and framework, then `Contents/Helpers/kovan-hook` (identifier `app.kovan.hook`), then the app (no entitlements — checked); Hardened Runtime and secure timestamp on both; `kovan` CLI too once it exists |
| Notarization | required: the app (zip) and the DMG, both stapled; `notarytool` keychain profile `kovan-notary` |
| DMG | `Kovan-<version>.dmg`: the app and an `/Applications` link, HFS+ / UDZO, signed; SHA-256 beside it in `build/release/` |
| Public repository | a deterministic filtered export of the local repository (`scripts/export-public.py` → `build/public.git`): author / committer "Ulaşcan Ertürk", DCO sign-off on every commit, private working files and work logs left out; pushed only after `scripts/audit-history.py --public` reports nothing — [[0018-public-repository-export]], [[public-export]] |
| License | Apache-2.0 for the whole repository; contributions under DCO 1.1 (`Signed-off-by`); root `LICENSE` + `NOTICE` (third-party list) and an acknowledgements text in the app bundle; no per-file headers; "Kovan" name and logo not licensed — [[0017-apache-license-dco]] |
| Package | main channel: notarized `.dmg` on GitHub Releases + Sparkle; no Mac App Store — [[0007-developer-id-distribution]] |
| Homebrew | own tap `ulascanerturk/homebrew-kovan` (public): `brew install --cask ulascanerturk/kovan/kovan` (the full name trusts the cask; the short name needs `brew trust --cask ulascanerturk/kovan/kovan`, Homebrew tap trust). The cask's single source is `packaging/homebrew/kovan.rb` (`auto_updates true`, `livecheck` `:github_latest`, arm64, macOS 14+; `zap` keeps `~/.kovan` and the Keychain); `scripts/cask.sh DMG --tap DIR` writes version and SHA-256 and copies it to the tap; the tap's CI runs `brew style` and `brew audit --cask --strict --online`. Official `homebrew/cask` after its notability criterion — [[ROADMAP#^f2-ops-06]], [[ROADMAP#^f5-ops-03]] |
| CLI install | Settings → symlink `/usr/local/bin/kovan` with an authorization prompt |
| Versioning | SemVer, `CFBundleShortVersionString` + build number |
| Uninstall | "remove all hooks" command offered before deletion |

Secret names (GitHub Actions): `KOVAN_DEVELOPER_ID_P12_BASE64`, `KOVAN_DEVELOPER_ID_P12_PASSWORD`, `KOVAN_NOTARY_KEY_P8_BASE64`, `KOVAN_NOTARY_KEY_ID`, `KOVAN_NOTARY_ISSUER_ID`, `KOVAN_TEAM_ID`, `KOVAN_SPARKLE_PRIVATE_KEY`. Local release: `KOVAN_SIGN_IDENTITY`, `KOVAN_TEAM_ID`, `KOVAN_NOTARY_PROFILE` (environment, no secret values).

## Updates

Sparkle 2.10.1 ([[0020-sparkle-updates]], [[release-signing]]). The appcast lives on GitHub Pages, the DMGs on GitHub Releases; stable and beta share one appcast (`sparkle:channel` "beta" for tags with a pre-release part). `scripts/make-app.sh` embeds `Sparkle.framework` in `Contents/Frameworks` and writes `SUFeedURL` / `SUPublicEDKey` from `scripts/update-feed.json` (or `KOVAN_APPCAST_URL` / `KOVAN_SPARKLE_PUBLIC_KEY`) plus `SUEnableSystemProfiling = false`; it also drops the build machine's absolute rpaths from the executable. `release.yml` builds the appcast after the DMG (published appcast fetched first, key from `KOVAN_SPARKLE_PRIVATE_KEY`, notes from `packaging/release-notes/` embedded as `<description sparkle:format="markdown">`, so the update window needs no second request) and uploads it with the DMG. Feed: `https://ulascanerturk.github.io/projeler/kovan/appcast.xml` — the lead's personal site (its own repository, `ulascanerturk/ulascanerturk.github.io`, Astro, deployed by its own workflow) serves the appcast as a static file; public key in `scripts/update-feed.json` (matches the Keychain key, checked with `generate_keys -p`, 2026-12-10). The update check is Kovan's only network call of its own and starts only after Sparkle's permission question ([[sdd#18.2 Tehdit modeli (özet)]]).

## Performance Harness

None yet. `[PLANNED]` from [[sdd#21.5 Performans testleri]]: `XCTMetric` tests for start-up, tab open, 100 MB `cat`, 50-session memory; synthetic key event → `present` signpost latency with p50 / p95 thresholds as a CI gate; Instruments template in the repository. Targets: [[terminal-map#Performance]].

## Obsidian Vault

`kovan-vault/` — open this folder (not the repository root) as the vault.

- Layout: `HOME.md`, `sdd.md`, `design/`, `roadmap/`, `adr/`, `references/`, `domains/`, `runbooks/`, `worklog/`, `_templates/`, `_attachments/`, `.obsidian/`.
- Conventions: [[methodology#Obsidian Vault Conventions]].
- Helper: `python3 scripts/vault.py {home | context NOTE | section "NOTE#Heading" | outline NOTE | backlinks NOTE | search REGEX | todos | check}` (the gate uses this copy; local tooling keeps an identical copy).
- Git-ignored UI state: `.obsidian/workspace.json`, `.obsidian/workspace-mobile.json`, `.obsidian/cache`, `.trash/`.

## Quality Gate

Defaults until the project is scaffolded:

```bash
swift format lint --strict --recursive App Packages Tools
swiftlint lint --strict
actionlint .github/workflows/*.yml          # ONLY if workflows changed and actionlint is installed
# ONLY if Kovan.xcodeproj or a Package.swift changed:
xcodebuild -project Kovan.xcodeproj -list
xcodebuild -project Kovan.xcodeproj -scheme Kovan -destination 'platform=macOS,arch=arm64' build
```

Release changes are verified on the release branch in CI — never notarize, sign for distribution or publish from a development machine without the lead's explicit approval.

## Known Issues / Gotchas

- [x] An Xcode build did not embed `kovan-hook`: `DataLocation.hookPath` was nil, sessions got no `KOVAN_*` variables and the installed hooks did nothing — status, approvals, model and context never updated. Fixed by the `kovan-hook` target and the "Embed Helpers" phase; the app now logs a warning when a bundled build has no helper — [[2026-12-09-fix-repo-xcode-embed-kovan-hook]].
- [ ] [REVIEW NEEDED] The Release configuration of the Xcode project (LTO) was not built after adding the `kovan-hook` target; only Debug was (`xcodebuild … -configuration Debug`).
- [x] SwiftLint 0.65.1 is installed on the development machine (Homebrew); `swift format` ships with the Swift toolchain.
- [x] The original `Kovan-Yazilim-Tasarim-Dokumani.md` at the repository root was removed; the text is in git history (`5797d57`) — [[0011-docs-in-vault]].
- [x] Documentation location (vault instead of `Docs/`) recorded — [[0011-docs-in-vault]].
- [ ] [REVIEW NEEDED] No git remote and no CI yet; `/merge-main` squash-merges locally until a remote exists.
- [x] The Xcode project is a hand-written `project.pbxproj`; `App/` is a file-system-synchronized group, so the file needs editing only for targets, packages and build settings.
- [ ] [REVIEW NEEDED] **Lead action:** open `Kovan.xcodeproj` in Xcode once and choose "Trust & Enable" for `SwiftTermBuildInfoPlugin`; decide whether CI may pass `-skipPackagePluginValidation` for an Xcode build — [[0014-swiftpm-app-build]].
- [ ] [REVIEW NEEDED] The CI workflow uses `macos-latest` and whatever Xcode that image selects; pin the runner image and Xcode version once a remote exists and the first run shows what is available.
- [x] The Dock showed the system's white "no icon" placeholder for the Xcode build although the bundle had the icon and the system drew it correctly (`NSRunningApplication.icon`): the Dock caches an app's icon by the bundle's modification date, and an incremental Xcode build never changes the `Kovan.app` directory itself — it kept the date of the first, icon-less build. Raising the build number did not help. The "Refresh Bundle Date" build phase renews the bundle's date on every build; by hand: `touch <path>/Kovan.app` — [[2026-12-09-fix-repo-dock-icon-bundle-date]], [[2026-12-09-fix-repo-bundle-date-script-sandbox]] (first, wrong diagnosis in [[2026-12-09-fix-window-layout-cursor-dock-icon-titlebar]]).
- [x] Run script phases run in a sandbox that may write only declared outputs — **but anything under `/tmp`, `/private/tmp` and `/var/folders` is always writable**, so a script tested with `-derivedDataPath` in a temporary directory can pass and still fail in Xcode's real DerivedData (`Operation not permitted`). Test script phases with a derived data path outside the temporary directories, e.g. the git-ignored `build/` — [[2026-12-09-fix-repo-bundle-date-script-sandbox]].
- [ ] [REVIEW NEEDED] The `Kovan` scheme is auto-generated, not shared (`xcshareddata`); a shared scheme is needed once a test action or launch arguments must be versioned.
