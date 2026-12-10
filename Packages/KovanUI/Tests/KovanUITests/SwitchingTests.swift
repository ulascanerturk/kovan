import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

@Suite("Model and account switching")
@MainActor
struct SwitchingTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests/checkout")
    private let opus = ModelRef(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", provider: .anthropic)
    private let sonnet = ModelRef(id: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", provider: .anthropic)
    private let catalog = ModelCatalog([
        .anthropic: [
            CatalogModel(id: "claude-opus-5-5", display: "Claude Opus 5.5", short: "Opus 5.5"),
            CatalogModel(id: "claude-sonnet-5-5", display: "Claude Sonnet 5.5", short: "Sonnet 5.5"),
        ]
    ])

    private func profile(_ name: String, letter: String) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: letter, colorToken: "account.teal",
            provider: .anthropic, agent: .claudeCode, planLabel: "Plan \(name)",
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/\(name)"))
    }

    /// A fixture with two Claude profiles, the catalog and one idle agent tab (Opus, first profile).
    @MainActor private struct Setup {
        let fixture: StoreFixture
        let work: AccountProfile
        let personal: AccountProfile
        let session: SessionID
        let group: GroupID
        var store: SessionStore { fixture.model.sessions }
        var process: FakeProcess { fixture.host.processes[0] }
        /// What was typed into the first tab's process.
        var typed: String { String(bytes: process.written, encoding: .utf8) ?? "" }
    }

    private func setUp(
        strategy: @escaping @Sendable (AgentKind, ModelRef) -> ModelSwitchStrategy = { _, model in
            .injectInput("/model \(model.id)\r")
        },
        status: Bool = true
    ) async throws -> Setup {
        let fixture = StoreFixture(modelSwitch: strategy)
        let work = profile("Work", letter: "W")
        let personal = profile("Personal", letter: "P")
        fixture.model.accounts.replaceAll([work, personal])
        fixture.model.modelCatalog = catalog
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openAgent(profile: work, model: opus, in: group, cwd: home)
        if status {
            fixture.model.sessions.apply(
                .sessionStarted(agentSessionID: "abc", model: opus, source: .startup), from: .claudeCode, to: id)
        }
        return Setup(fixture: fixture, work: work, personal: personal, session: id, group: group)
    }

    // MARK: Store

    @Test("live injection types /model <id> into the process and shows the model at once")
    func injection() async throws {
        let setup = try await setUp()
        #expect(setup.store.modelSwitchPlan(for: setup.session, to: sonnet) == .live)

        let outcome = try await setup.store.switchModel(setup.session, to: sonnet)

        #expect(outcome == .applied)
        #expect(setup.typed == "/model claude-sonnet-5-5\r")
        let meta = try #require(setup.store.sessions[setup.session]?.meta)
        #expect(meta.modelID == "claude-sonnet-5-5")
        #expect(meta.modelDisplayName == "Claude Sonnet 5.5")
        #expect(setup.store.sessions.count == 1)

        // The CLI's own report stays the source of truth and corrects the optimistic value.
        setup.store.apply(.modelChanged(opus), from: .claudeCode, to: setup.session)
        #expect(setup.store.sessions[setup.session]?.meta.modelID == "claude-opus-5-5")
    }

    @Test("while a turn runs the change waits and is typed when the agent is back at its prompt")
    func deferredUntilTurnEnds() async throws {
        let setup = try await setUp()
        setup.store.apply(.promptSubmitted(text: "work"), from: .claudeCode, to: setup.session)
        #expect(setup.store.modelSwitchPlan(for: setup.session, to: sonnet) == .afterTurn)

        let outcome = try await setup.store.switchModel(setup.session, to: sonnet)
        #expect(outcome == .deferred)
        #expect(setup.process.written.isEmpty)
        #expect(setup.store.sessions[setup.session]?.meta.modelID == "claude-opus-5-5")

        setup.store.apply(.turnCompleted, from: .claudeCode, to: setup.session)
        #expect(setup.typed == "/model claude-sonnet-5-5\r")
        #expect(setup.store.sessions[setup.session]?.meta.modelID == "claude-sonnet-5-5")
    }

    @Test("a restart strategy opens a new tab with the same account, directory and group; the old tab stays")
    func restartOpensNewTab() async throws {
        let setup = try await setUp(strategy: { _, _ in .restartWithResume })
        #expect(setup.store.modelSwitchPlan(for: setup.session, to: sonnet) == .newTab)

        let outcome = try await setup.store.switchModel(setup.session, to: sonnet)

        guard case .openedTab(let newID) = outcome else {
            Issue.record("expected a new tab, got \(outcome)")
            return
        }
        #expect(setup.store.sessions.count == 2)
        let old = try #require(setup.store.sessions[setup.session]?.meta)
        #expect(old.modelID == "claude-opus-5-5")
        let new = try #require(setup.store.sessions[newID]?.meta)
        #expect(new.accountID == setup.work.id)
        #expect(new.groupID == setup.group)
        #expect(new.workingDirectory == home)
        #expect(new.modelID == "claude-sonnet-5-5")
        #expect(setup.store.activeSessionID == newID)
        #expect(setup.fixture.agents.requests.last?.model == sonnet)
    }

    @Test("an unsupported strategy changes nothing and the app model reports an error")
    func unsupported() async throws {
        let setup = try await setUp(strategy: { _, _ in .unsupported })
        #expect(setup.store.modelSwitchPlan(for: setup.session, to: sonnet) == .unavailable)

        await #expect(throws: SessionError.modelSwitchUnsupported) {
            try await setup.store.switchModel(setup.session, to: sonnet)
        }
        await setup.fixture.model.switchModel(to: sonnet, account: nil)

        #expect(setup.fixture.model.lastError == SessionError.modelSwitchUnsupported.errorDescription)
        #expect(setup.store.sessions.count == 1)
        #expect(setup.store.sessions[setup.session]?.meta.modelID == "claude-opus-5-5")
        #expect(setup.process.written.isEmpty)
    }

    @Test("a plain shell tab has no model to switch")
    func shellHasNoModel() async throws {
        let fixture = StoreFixture(modelSwitch: { _, model in .injectInput("/model \(model.id)\r") })
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)

        #expect(fixture.model.sessions.modelSwitchPlan(for: id, to: sonnet) == .unavailable)
        await #expect(throws: SessionError.noModelOnShell) {
            try await fixture.model.sessions.switchModel(id, to: sonnet)
        }
        #expect(SwitchingChoices(app: fixture.model).modelChoices().isEmpty)
    }

    @Test("another account always opens a new tab with that profile in the same directory and group")
    func accountSwitch() async throws {
        let setup = try await setUp()

        let newID = try await setup.store.switchAccount(setup.session, to: setup.personal)

        #expect(setup.store.sessions.count == 2)
        #expect(setup.store.sessions[setup.session]?.meta.accountID == setup.work.id)
        let new = try #require(setup.store.sessions[newID]?.meta)
        #expect(new.accountID == setup.personal.id)
        #expect(new.groupID == setup.group)
        #expect(new.workingDirectory == home)
        #expect(setup.fixture.agents.requests.last?.profile == setup.personal)
    }

    @Test("from a plain shell tab an account choice simply opens an agent tab there")
    func accountSwitchFromShell() async throws {
        let fixture = StoreFixture()
        let personal = profile("Personal", letter: "P")
        fixture.model.accounts.replaceAll([personal])
        let group = fixture.model.workspace.createGroup(name: "g")
        let shell = try await fixture.model.sessions.openShell(in: group, cwd: home)

        let newID = try await fixture.model.sessions.switchAccount(shell, to: personal)

        #expect(fixture.model.sessions.sessions[shell]?.meta.agent == AgentKind.none)
        let new = try #require(fixture.model.sessions.sessions[newID]?.meta)
        #expect(new.agent == .claudeCode)
        #expect(new.accountID == personal.id)
        #expect(new.workingDirectory == home)
    }

    @Test("the header, sidebar, tab and status bar read the same session meta that the switch updates")
    func oneSource() async throws {
        let setup = try await setUp()
        try await setup.store.switchModel(setup.session, to: sonnet)
        let session = try #require(setup.store.sessions[setup.session])
        #expect(session.meta.shortModelName == "Sonnet 5.5")
    }

    // MARK: Palette

    private func palette(_ setup: Setup, scope: PaletteScope = .all, query: String = "") -> PaletteModel {
        let palette = PaletteModel(app: setup.fixture.model)
        palette.present(scope: scope, query: query)
        return palette
    }

    @Test("the query \"opus\" finds one model row per account, the current account first and marked current")
    func modelRows() async throws {
        let setup = try await setUp()
        let palette = palette(setup, query: "opus")

        let rows = palette.sections.first { $0.section == .models }?.rows ?? []
        #expect(rows.map(\.item.title) == ["Claude Opus 5.5", "Claude Opus 5.5"])
        #expect(rows[0].item.badge?.letter == "W")
        #expect(
            rows[0].item.detail == "\(Strings.format("switch.withAccount", "Work")) · \(Strings.text("switch.current"))"
        )
        #expect(rows[1].item.badge?.letter == "P")
        #expect(
            rows[1].item.detail
                == "\(Strings.format("switch.withAccount", "Personal")) · \(Strings.text("switch.plan.newTab"))")
        #expect(rows[1].item.shortcut == "⌥⏎")
        #expect(palette.sections.first?.section == .models)
    }

    @Test("a model row says live change, and ⏎ applies it to the active tab")
    func enterAppliesToActiveTab() async throws {
        let setup = try await setUp()
        let palette = palette(setup, query: "sonnet")
        let first = try #require(palette.rows.first)
        #expect(first.item.detail?.hasSuffix(Strings.text("switch.plan.live")) == true)

        palette.runSelected()
        await setup.fixture.settle()

        #expect(setup.typed == "/model claude-sonnet-5-5\r")
        #expect(setup.store.sessions[setup.session]?.meta.modelID == "claude-sonnet-5-5")
        #expect(setup.store.sessions.count == 1)
    }

    @Test("⌥⏎ applies the highlighted model to a new tab")
    func optionEnterOpensNewTab() async throws {
        let setup = try await setUp()
        let palette = palette(setup, query: "sonnet")

        palette.runSelected(inNewTab: true)
        await setup.fixture.settle()

        #expect(setup.store.sessions.count == 2)
        #expect(setup.process.written.isEmpty)
        let new = try #require(setup.store.sessions.values.first { $0.id != setup.session })
        #expect(new.meta.modelID == "claude-sonnet-5-5")
        #expect(new.meta.accountID == setup.work.id)
    }

    @Test("a model row of another account opens a new tab under that account with the model")
    func modelOfOtherAccount() async throws {
        let setup = try await setUp()
        let palette = palette(setup, scope: .models, query: "sonnet")
        palette.moveSelection(by: 1)
        #expect(palette.rows[1].item.badge?.letter == "P")

        palette.runSelected()
        await setup.fixture.settle()

        let new = try #require(setup.store.sessions.values.first { $0.id != setup.session })
        #expect(new.meta.accountID == setup.personal.id)
        #expect(new.meta.modelID == "claude-sonnet-5-5")
        #expect(setup.process.written.isEmpty)
    }

    @Test("the scopes list only their kind; accounts show the plan, the active one marked, usage when known")
    func scopes() async throws {
        let setup = try await setUp()
        setup.fixture.model.accounts.setUsage(
            AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 58)]), for: setup.work.id)

        let models = palette(setup, scope: .models)
        #expect(Set(models.sections.map(\.section)) == [.models])
        #expect(models.rows.count == 4)
        #expect(models.target?.title == "checkout")

        let accounts = palette(setup, scope: .accounts)
        #expect(Set(accounts.sections.map(\.section)) == [.accounts])
        let rows = accounts.rows
        #expect(rows.map(\.item.title) == ["Work", "Personal"])
        #expect(rows[0].item.subtitle == "Plan Work")
        #expect(rows[0].item.tileBadge?.letter == "W")
        let usage = Strings.format("switch.usage", 58)
        #expect(rows[0].item.detail == "\(Strings.text("switch.account.active")) · \(usage)")
        // No usage reported: nothing is estimated; the row says what it does.
        #expect(rows[1].item.detail == Strings.text("switch.plan.newTab"))
    }

    @Test("in the general scope the model and account rows come after terminals and commands")
    func generalOrder() async throws {
        let setup = try await setUp()
        let palette = palette(setup)
        #expect(palette.sections.map(\.section) == [.terminals, .commands, .models, .accounts])
    }

    @Test("an account row opens a new tab under that account")
    func accountRowRuns() async throws {
        let setup = try await setUp()
        let palette = palette(setup, scope: .accounts, query: "personal")

        palette.runSelected()
        await setup.fixture.settle()

        let new = try #require(setup.store.sessions.values.first { $0.id != setup.session })
        #expect(new.meta.accountID == setup.personal.id)
        #expect(setup.store.sessions.count == 2)
    }

    @Test("with a plain shell active the model scope asks for an agent tab")
    func modelScopeOnShell() async throws {
        let fixture = StoreFixture()
        fixture.model.modelCatalog = catalog
        let group = fixture.model.workspace.createGroup(name: "g")
        try await fixture.model.sessions.openShell(in: group, cwd: home)
        let palette = PaletteModel(app: fixture.model)
        palette.present(scope: .models)
        #expect(palette.rows.isEmpty)
        #expect(palette.emptyState == .needsAgentTab)
    }
}
