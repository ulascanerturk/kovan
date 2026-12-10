import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Palette model")
@MainActor
struct PaletteModelTests {
    private func makePalette() -> (PaletteModel, StoreFixture) {
        let fixture = StoreFixture()
        DemoWorkspace.populate(fixture.model)
        let palette = PaletteModel(app: fixture.model)
        palette.present()
        return (palette, fixture)
    }

    private func titles(_ palette: PaletteModel, in section: PaletteSection? = nil) -> [String] {
        palette.sections.filter { section == nil || $0.section == section }.flatMap(\.rows).map(\.item.title)
    }

    @Test("the demo workspace yields every terminal, in sidebar order with its ⌘n, then the commands")
    func itemsFromDemoWorkspace() throws {
        let (palette, _) = makePalette()
        #expect(palette.sections.map(\.section) == [.terminals, .commands, .accounts])
        let terminals = try #require(palette.sections.first)
        #expect(terminals.rows.count == 8)
        #expect(terminals.rows.first?.item.title == "Checkout refactor")
        #expect(terminals.rows.map(\.item.shortcut) == (1...8).map { "⌘\($0)" })

        let first = terminals.rows[0].item
        #expect(first.subtitle == "ödeme-servisi")
        #expect(first.detail == "Opus 5.5")
        #expect(first.badge?.letter == "Ş")
        #expect(first.status == .running)
        let account = Strings.format("a11y.account", "Şirket")
        #expect(
            first.accessibilityLabel
                == "Checkout refactor, \(account), Claude Opus 5.5, \(Strings.text("status.running"))")

        let shell = terminals.rows[7].item
        #expect(shell.badge?.letter == "$")
        #expect(shell.accessibilityLabel.hasSuffix(Strings.text("status.idle")))

        let commandTitles = titles(palette, in: .commands)
        #expect(commandTitles.contains(Strings.text("palette.command.newShell")))
        #expect(commandTitles.contains(Strings.text("palette.command.closeTab")))
        let goTo = (1...8).map { Strings.format("palette.command.goToTab", $0) }
        #expect(goTo.allSatisfy(commandTitles.contains))
        #expect(!commandTitles.contains(Strings.format("palette.command.goToTab", 9)))
    }

    @Test("scopes limit the sections; the model scope needs a catalog, the account scope lists the profiles")
    func scopes() {
        let (palette, fixture) = makePalette()
        palette.setScope(.terminals)
        #expect(palette.sections.map(\.section) == [.terminals])
        palette.setScope(.commands)
        #expect(palette.sections.map(\.section) == [.commands])

        // The fixture's catalog is empty: no model rows, but the scope is fed.
        palette.setScope(.models)
        #expect(palette.rows.isEmpty)
        #expect(palette.emptyState == .nothingOpen(.models))
        #expect(palette.target?.title == "Checkout refactor")
        let current = Strings.format("palette.target.current", "Claude Opus 5.5 / Şirket")
        #expect(palette.target?.detail == "ödeme-servisi · \(current)")
        palette.setScope(.accounts)
        #expect(palette.rows.map(\.item.title) == ["Şirket", "Kişisel", "OpenAI", "Google"])
        #expect(palette.isAvailable(.terminals) && palette.isAvailable(.models))
        _ = fixture

        palette.setScope(.terminals)
        #expect(palette.target == nil)
    }

    @Test("⇥ cycles through the six scopes and wraps; backspace in an empty field leaves a scope")
    func cycling() {
        let (palette, _) = makePalette()
        var seen: [PaletteScope] = []
        for _ in 0..<6 {
            palette.cycleScope()
            seen.append(palette.scope)
        }
        #expect(seen == [.terminals, .files, .models, .accounts, .commands, .all])
        palette.cycleScope(forward: false)
        #expect(palette.scope == .commands)

        #expect(palette.backspaceOnEmptyQuery())
        #expect(palette.scope == .all)
        #expect(!palette.backspaceOnEmptyQuery())
        palette.setScope(.terminals)
        palette.setQuery("a")
        #expect(!palette.backspaceOnEmptyQuery())
    }

    @Test("the query finds terminals by title, group, model and account, folded for Turkish")
    func querying() {
        let (palette, _) = makePalette()
        palette.setScope(.terminals)
        palette.setQuery("api")
        #expect(titles(palette).first == "API testleri")

        palette.setQuery("gpt")
        // A model name matches through the keywords; the scattered g-p-t of "Staging deploy altyapı" ranks after.
        #expect(Set(titles(palette).prefix(2)) == ["PR #482 inceleme", "Runbook yazımı"])
        #expect(titles(palette).last == "Staging deploy")

        palette.setQuery("odeme")
        #expect(Set(titles(palette)) == ["Checkout refactor", "API testleri", "PR #482 inceleme"])

        palette.setQuery("kisisel")
        #expect(titles(palette) == ["Onboarding ekranı"])

        palette.setQuery("zzzz")
        #expect(palette.rows.isEmpty)
        #expect(palette.emptyState == .noResults)
    }

    @Test("highlight ranges point into the title and the group, not into the keywords")
    func highlighting() throws {
        let (palette, _) = makePalette()
        palette.setScope(.terminals)
        palette.setQuery("api")
        let row = try #require(palette.rows.first)
        #expect(row.titleRanges == [0..<3])
        #expect(row.subtitleRanges.isEmpty)

        palette.setQuery("mobil")
        let byGroup = try #require(palette.rows.first)
        #expect(byGroup.item.subtitle == "mobil-uygulama")
        #expect(byGroup.subtitleRanges == [0..<5])
    }

    @Test("ties keep the sidebar order, terminals of the active group first")
    func ordering() {
        let (palette, _) = makePalette()
        palette.setScope(.terminals)
        #expect(titles(palette).prefix(3) == ["Checkout refactor", "API testleri", "PR #482 inceleme"])
        // The active session is in the first group; its siblings rank before other groups on a tie.
        palette.setQuery("e")
        let scores = palette.rows.map(\.item.contextRank)
        #expect(scores == scores.sorted(by: >) || Set(scores) == [0, 1])
    }

    @Test("↑ ↓ move the highlight and wrap around")
    func selection() {
        let (palette, _) = makePalette()
        palette.setScope(.terminals)
        let ids = palette.rows.map(\.id)
        #expect(palette.selectedID == ids.first)
        palette.moveSelection(by: 1)
        #expect(palette.selectedID == ids[1])
        palette.moveSelection(by: -1)
        palette.moveSelection(by: -1)
        #expect(palette.selectedID == ids.last)
        palette.moveSelection(by: 1)
        #expect(palette.selectedID == ids.first)

        palette.select(ids[3])
        #expect(palette.selectedID == ids[3])
        palette.setQuery("onboarding")
        #expect(palette.selectedID == palette.rows.first?.id)
    }

    @Test("running a terminal item closes the palette first and then focuses the session")
    func runningATerminal() throws {
        let (palette, fixture) = makePalette()
        var events: [String] = []
        palette.onDismiss = {
            events.append("dismiss:\(fixture.model.sessions.activeSession?.meta.title ?? "-")")
        }
        palette.setScope(.terminals)
        palette.setQuery("crash")
        palette.runSelected()
        #expect(events == ["dismiss:Checkout refactor"])
        #expect(fixture.model.sessions.activeSession?.meta.title == "Crash ayıklama")
    }

    @Test("running a command performs it")
    func runningCommands() throws {
        let (palette, fixture) = makePalette()
        let model = fixture.model
        var inspectorToggles = 0
        model.onToggleInspector = { inspectorToggles += 1 }
        var sidebarToggles = 0
        model.onToggleSidebar = { sidebarToggles += 1 }
        palette.setScope(.commands)

        func run(_ title: String) throws {
            palette.setQuery(title)
            let row = try #require(palette.rows.first { $0.item.title == title })
            palette.run(row.id)
        }

        try run(Strings.text("palette.command.toggleInspector"))
        #expect(inspectorToggles == 1)
        try run(Strings.text("palette.command.toggleSidebar"))
        #expect(sidebarToggles == 1)

        try run(Strings.format("palette.command.goToTab", 3))
        #expect(model.sessions.activeSession?.meta.title == "PR #482 inceleme")

        let groups = model.workspace.groups.count
        try run(Strings.text("palette.command.newGroup"))
        #expect(model.workspace.groups.count == groups + 1)
    }

    @Test("the item that was run comes first next time on equal scores")
    func recency() throws {
        let (palette, _) = makePalette()
        palette.setScope(.terminals)
        let last = try #require(palette.rows.last)
        palette.run(last.id)
        #expect(palette.recents == [last.id])
        palette.present(scope: .terminals)
        #expect(palette.rows.first?.id == last.id)
    }

    @Test("a source added later feeds its scope without any other change")
    func extraSource() {
        struct ModelSource: PaletteItemSource {
            var section: PaletteSection { .models }

            func items() -> [PaletteItem] {
                [
                    PaletteItem(
                        id: "model:1", section: .models, title: "Claude Sonnet 5.5", subtitle: "Anthropic",
                        action: .command(.toggleInspector))
                ]
            }
        }
        let fixture = StoreFixture()
        let palette = PaletteModel(app: fixture.model, sources: [ModelSource()])
        palette.present(scope: .models)
        #expect(palette.isAvailable(.models))
        #expect(palette.emptyState == nil)
        #expect(titles(palette) == ["Claude Sonnet 5.5"])
        palette.setQuery("sonet")
        #expect(titles(palette) == ["Claude Sonnet 5.5"])
    }

    @Test("with no terminals open the terminals scope says so, and close tab is not offered")
    func noTerminals() {
        let fixture = StoreFixture()
        let palette = PaletteModel(app: fixture.model)
        palette.present(scope: .terminals)
        #expect(palette.emptyState == .nothingOpen(.terminals))
        palette.setScope(.commands)
        #expect(!titles(palette).contains(Strings.text("palette.command.closeTab")))
    }

    @Test("the palette offers the launcher and the accounts screen, and runs them")
    func launcherAndAccounts() throws {
        let (palette, fixture) = makePalette()
        var opened: [String] = []
        fixture.model.onOpenLauncher = { opened.append("launcher") }
        fixture.model.onOpenAccounts = { opened.append("accounts") }

        for key in ["palette.command.newAgent", "palette.command.accounts"] {
            palette.present()
            let id = try #require(palette.sections.flatMap(\.rows).first { $0.item.title == Strings.text(key) }?.id)
            palette.run(id)
        }

        #expect(opened == ["launcher", "accounts"])
    }

    @Test("an ended session can be started again from the palette; a running one is not offered")
    func restartCommand() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: FileManager.default.temporaryDirectory)
        let palette = PaletteModel(app: fixture.model)
        let restart = Strings.text("palette.command.restart")
        palette.present()
        #expect(!titles(palette, in: .commands).contains(restart))

        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        palette.present()
        let row = try #require(palette.sections.flatMap(\.rows).first { $0.item.title == restart })
        palette.run(row.id)
        await fixture.settle()

        #expect(fixture.host.specs.count == 2)
        #expect(fixture.model.sessions.sessions[id]?.process != nil)
    }

    @Test("the next waiting session is offered only while one waits")
    func nextWaitingCommand() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let waiting = try await sessions.openShell(in: group, cwd: FileManager.default.temporaryDirectory)
        _ = try await sessions.openShell(in: group, cwd: FileManager.default.temporaryDirectory)
        let palette = PaletteModel(app: fixture.model)
        let title = Strings.text("palette.command.nextWaiting")
        palette.present()
        #expect(!titles(palette, in: .commands).contains(title))

        let request = ApprovalRequest(id: "r", toolName: "Bash", command: "ls")
        sessions.apply(
            .sessionStarted(agentSessionID: "a", model: nil, source: .startup), from: .claudeCode, to: waiting)
        sessions.apply(.approvalRequested(request), from: .claudeCode, to: waiting)
        palette.present()
        let row = try #require(palette.sections.flatMap(\.rows).first { $0.item.title == title })
        palette.run(row.id)

        #expect(sessions.activeSessionID == waiting)
    }
}
