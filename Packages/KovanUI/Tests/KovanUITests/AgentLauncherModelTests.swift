import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

@Suite("Agent launcher")
@MainActor
struct AgentLauncherModelTests {
    private let services = FakeProfileServices()
    private let work = makeTestProfile("Work")
    private let personal = makeTestProfile("Personal", defaultModel: "claude-sonnet-5-5")

    private func launcher(
        _ fixture: StoreFixture, profiles: [AccountProfile]? = nil
    ) -> AgentLauncherModel {
        fixture.model.modelCatalog = ModelCatalog([
            .anthropic: [
                CatalogModel(id: "claude-opus-5-5", display: "Claude Opus 5.5", short: "Opus 5.5"),
                CatalogModel(id: "claude-sonnet-5-5", display: "Claude Sonnet 5.5", short: "Sonnet 5.5"),
            ]
        ])
        for profile in profiles ?? [work, personal] { fixture.model.accounts.save(profile) }
        fixture.model.workspace.createGroup(name: "alpha")
        let beta = fixture.model.workspace.createGroup(name: "beta")
        _ = beta
        return AgentLauncherModel(app: fixture.model, services: services)
    }

    @Test("it opens on the first account with the CLI default model, the home directory and the first group")
    func defaults() {
        let fixture = StoreFixture()
        let model = launcher(fixture)
        model.present()

        #expect(model.selectedAccountID == work.id)
        #expect(model.selectedModel == nil)
        #expect(model.modelChoices.map(\.id) == ["default", "claude-opus-5-5", "claude-sonnet-5-5"])
        #expect(model.directory == FileManager.default.homeDirectoryForCurrentUser)
        #expect(model.selectedGroup?.name == "alpha")
        #expect(model.field == .account)
    }

    @Test("an account's default model is preselected")
    func accountDefaultModel() {
        let fixture = StoreFixture()
        let model = launcher(fixture)
        model.present()
        model.selectAccount(personal.id)
        #expect(model.selectedModel?.id == "claude-sonnet-5-5")
        model.selectAccount(work.id)
        #expect(model.selectedModel == nil)
    }

    @Test("⏎ starts an agent with the chosen account, model, directory and group, and closes the launcher")
    func startOpensAgent() async throws {
        let fixture = StoreFixture()
        let model = launcher(fixture)
        var dismissed = 0
        model.onDismiss = { dismissed += 1 }
        model.present()
        let directory = URL(fileURLWithPath: "/tmp/kovan-tests/checkout")
        model.setDirectory(directory)
        model.selectGroup(try #require(fixture.model.workspace.groups.last?.id))
        model.selectAccount(personal.id)
        model.selectModelChoice("claude-opus-5-5")

        #expect(model.handleKey(.return))
        #expect(dismissed == 1)
        await fixture.settle()

        let request = try #require(fixture.agents.requests.first)
        #expect(request.profile.id == personal.id)
        #expect(request.model?.id == "claude-opus-5-5")
        #expect(request.workingDirectory == directory)
        let session = try #require(fixture.model.sessions.activeSession)
        #expect(session.meta.accountID == personal.id)
        #expect(fixture.model.workspace.group(session.meta.groupID)?.name == "beta")
    }

    @Test("the active session's account, directory and group are the defaults")
    func followsActiveSession() async throws {
        let fixture = StoreFixture()
        let model = launcher(fixture)
        let group = try #require(fixture.model.workspace.groups.last?.id)
        let directory = URL(fileURLWithPath: "/tmp/kovan-tests/active")
        try await fixture.model.sessions.openAgent(profile: personal, model: nil, in: group, cwd: directory)

        model.present()
        #expect(model.selectedAccountID == personal.id)
        #expect(model.directory == directory)
        #expect(model.selectedGroup?.id == group)
    }

    @Test("arrows move within a field, ⇥ and ⇧⇥ move between fields")
    func keyboard() {
        let fixture = StoreFixture()
        let model = launcher(fixture)
        model.present()

        _ = model.handleKey(.down)
        #expect(model.selectedAccountID == personal.id)
        _ = model.handleKey(.down)
        #expect(model.selectedAccountID == personal.id, "stops at the last account")
        _ = model.handleKey(.up)
        #expect(model.selectedAccountID == work.id)

        _ = model.handleKey(.tab)
        #expect(model.field == .model)
        _ = model.handleKey(.right)
        #expect(model.selectedModel?.id == "claude-opus-5-5")
        _ = model.handleKey(.left)
        #expect(model.selectedModel == nil)

        _ = model.handleKey(.tab)
        _ = model.handleKey(.tab)
        #expect(model.field == .group)
        _ = model.handleKey(.down)
        #expect(model.selectedGroup?.name == "beta")
        _ = model.handleKey(.down)
        #expect(model.selectedGroup?.name == "alpha", "the group list wraps")

        _ = model.handleKey(.tab)
        #expect(model.field == .account)
        _ = model.handleKey(.backtab)
        #expect(model.field == .group)
    }

    @Test("esc closes the launcher")
    func escape() {
        let fixture = StoreFixture()
        let model = launcher(fixture)
        var dismissed = false
        model.onDismiss = { dismissed = true }
        #expect(model.handleKey(.escape))
        #expect(dismissed)
    }

    @Test("without accounts ⏎ opens the account screen instead of starting anything")
    func emptyState() {
        let fixture = StoreFixture()
        let model = launcher(fixture, profiles: [])
        var managed = 0
        model.onManageAccounts = { managed += 1 }
        model.present()

        #expect(!model.canStart)
        #expect(model.start() == nil)
        _ = model.handleKey(.return)
        #expect(managed == 1)
        #expect(fixture.agents.requests.isEmpty)
    }

    @Test("a failed launch is reported through lastError and leaves an exited tab")
    func failure() async throws {
        let fixture = StoreFixture()
        let model = launcher(fixture)
        fixture.agents.failNextLaunch()
        model.present()
        await (try #require(model.start())).value

        #expect(fixture.model.lastError != nil)
        #expect(fixture.model.sessions.activeSession?.status == .exited)
    }

    @Test("the directory comes from the panel, and a cancelled panel keeps the old one")
    func chooseDirectory() async {
        let fixture = StoreFixture()
        let model = launcher(fixture)
        model.present()
        let chosen = URL(fileURLWithPath: "/tmp/kovan-tests/chosen")
        model.chooseDirectory = { _ in chosen }
        await model.pickDirectory()
        #expect(model.directory == chosen)
        #expect(model.field == .directory)

        model.chooseDirectory = { _ in nil }
        await model.pickDirectory()
        #expect(model.directory == chosen)
    }

    @Test("the choices are what the account's CLI listed; a choice the list lacks is kept")
    func listedModels() async {
        let fixture = StoreFixture()
        let service = FakeAssistantService()
        service.list(
            [CatalogModel(id: "claude-opus-5-6", display: "Claude Opus 5.6", short: "Opus 5.6")], for: .claudeCode)
        fixture.model.assistantService = service
        let model = launcher(fixture)
        model.present()
        #expect(await eventually { model.modelChoices.map(\.id) == ["default", "claude-opus-5-6"] })

        // Chosen from the catalog before the CLI answered: still what the agent starts with.
        model.selectAccount(personal.id)
        #expect(model.selectedModel?.id == "claude-sonnet-5-5")
        #expect(
            await eventually { model.modelChoices.map(\.id) == ["default", "claude-opus-5-6", "claude-sonnet-5-5"] })
        #expect(model.selectedModel?.displayName == "Claude Sonnet 5.5")
    }
}
