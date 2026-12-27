import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

/// Models as a local server would list them.
private func listed(_ ids: String...) -> [CatalogModel] {
    ids.map { CatalogModel(id: $0, display: $0, short: $0) }
}

@Suite("Local model profiles", .timeLimit(.minutes(1)))
@MainActor
struct LocalModelProfileTests {
    private let home = FileManager.default.temporaryDirectory

    private func localProfile(
        _ name: String = "Yerel", agent: AgentKind = .claudeCode, kind: LocalModelServer.Kind = .ollama,
        model: String? = "qwen-test"
    ) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: String(name.prefix(1)), colorToken: "account.teal",
            provider: .local, agent: agent, planLabel: kind.productName,
            configDirectory: FakeProfileServices.base.appendingPathComponent(name.lowercased()),
            defaultModelID: model, localServer: LocalModelServer(kind: kind))
    }

    // MARK: The form

    @Test("choosing the local model asks the server, takes its first model and saves a local profile")
    func createsLocalProfile() async throws {
        let services = FakeProfileServices()
        services.localModelResult.withLock { $0 = .success(listed("qwen-test", "coder")) }
        let fixture = StoreFixture()
        let form = ProfileFormModel(app: fixture.model, services: services)
        #expect(form.offersLocal && form.offersSource)
        #expect(services.localModelRequests.withLock { $0 }.isEmpty, "nothing is asked before the user chooses it")

        form.setSource(.local)
        #expect(form.isLocal)
        #expect(!form.acceptsAPIKey && !form.isLinking)
        #expect(await eventually { form.local.listState == .loaded })
        #expect(form.local.models.map(\.id) == ["qwen-test", "coder"])
        #expect(form.local.modelID == "qwen-test")
        #expect(services.localModelRequests.withLock { $0 } == [LocalModelServer(kind: .ollama)])

        form.setName("Yerel")
        form.submit()
        guard case .review = form.step else {
            Issue.record("the hook step did not open: \(form.issues) \(form.errorMessage ?? "")")
            return
        }
        form.approveAndInstall()
        guard case .saved(let profile) = form.step else {
            Issue.record("the profile was not saved")
            return
        }
        #expect(profile.provider == .local)
        #expect(profile.agent == .claudeCode)
        #expect(profile.localServer == LocalModelServer(kind: .ollama))
        #expect(profile.defaultModelID == "qwen-test")
        #expect(profile.planLabel == "Ollama")
        #expect(profile.secretRefs.isEmpty)
        #expect(fixture.model.accounts.account(profile.id)?.isLocal == true)
        #expect(services.calls.contains(.installHooks(profile.id)))
    }

    @Test("with the server down the model is typed; without one the profile is not saved")
    func serverDown() async {
        let services = FakeProfileServices()
        let form = ProfileFormModel(app: StoreFixture().model, services: services)
        form.setSource(.local)
        #expect(await eventually { form.local.listState == .failed(.unreachable) })
        form.setName("Yerel")

        form.submit()
        #expect(form.issues == [.localModelMissing])
        #expect(form.localModelIssue == .localModelMissing)
        #expect(form.step == .details)

        form.local.setModel("  typed-model  ")
        form.submit()
        guard case .review = form.step else {
            Issue.record("a typed model is enough")
            return
        }
        form.saveWithoutHooks()
        guard case .saved(let profile) = form.step else { return }
        #expect(profile.defaultModelID == "typed-model")
    }

    @Test("an address that is not this Mac's is refused in the form and never asked")
    func addressNotLoopback() async {
        let services = FakeProfileServices()
        let form = ProfileFormModel(app: StoreFixture().model, services: services)
        form.setSource(.local)
        #expect(await eventually { form.local.listState != .loading })
        let asked = services.localModelRequests.withLock { $0.count }

        form.local.setAddress("http://192.168.1.20:11434")
        #expect(form.local.server == nil)
        form.local.loadModels()
        #expect(form.local.listState == .failed(.notLoopback))
        #expect(services.localModelRequests.withLock { $0.count } == asked, "no request for another machine")

        form.setName("Yerel")
        form.local.setModel("qwen-test")
        form.submit()
        #expect(form.issues == [.localServerNotLoopback])
        #expect(form.localAddressIssue == .localServerNotLoopback)
        #expect(form.step == .details)
    }

    @Test("the other product brings its own default address; an address the user typed stays")
    func kindAndAddress() async {
        let services = FakeProfileServices()
        let form = ProfileFormModel(app: StoreFixture().model, services: services).local
        form.setKind(.lmStudio)
        #expect(form.address == "http://localhost:1234")
        #expect(await eventually { services.localModelRequests.withLock { $0 } == [LocalModelServer(kind: .lmStudio)] })

        form.setAddress("127.0.0.1:4321")
        #expect(form.listState == .idle, "what was listed for the old address is forgotten")
        #expect(form.server?.baseURL.absoluteString == "http://127.0.0.1:4321")
        form.setKind(.ollama)
        #expect(form.address == "127.0.0.1:4321")
    }

    @Test("a Codex profile uses the server's default address and no account linking")
    func codex() async throws {
        let services = FakeProfileServices(supportedAgents: [.claudeCode, .codex])
        services.localModelResult.withLock { $0 = .success(listed("gpt-oss-test")) }
        let form = ProfileFormModel(app: StoreFixture().model, services: services)
        form.setAgent(.codex)
        #expect(!form.offersLinking && form.offersLocal && form.offersSource)

        form.setSource(.local)
        #expect(!form.local.addressIsEditable)
        form.local.setAddress("http://127.0.0.1:9999")
        #expect(form.local.address == "http://localhost:11434", "the field is closed for Codex")
        #expect(await eventually { form.local.modelID == "gpt-oss-test" })

        form.setName("Codex yerel")
        form.submit()
        form.saveWithoutHooks()
        guard case .saved(let profile) = form.step else {
            Issue.record("the profile was not saved: \(form.issues)")
            return
        }
        #expect(profile.agent == .codex)
        #expect(profile.provider == .local)
        #expect(profile.localServer?.usesDefaultAddress == true)
    }

    @Test("switching the agent keeps the local choice; a custom address goes back to the default for Codex")
    func agentSwitch() {
        let services = FakeProfileServices(supportedAgents: [.claudeCode, .codex])
        let form = ProfileFormModel(app: StoreFixture().model, services: services)
        form.setSource(.local)
        form.local.setAddress("http://127.0.0.1:4321")
        form.setAgent(.codex)
        #expect(form.source == .local && form.isLocal)
        #expect(form.local.address == "http://localhost:11434")
        form.setSource(.new)
        #expect(!form.isLocal)
    }

    @Test("editing a local profile shows its server and model and saves a changed model")
    func edits() async {
        let services = FakeProfileServices()
        services.localModelResult.withLock { $0 = .success(listed("qwen-test", "coder")) }
        let fixture = StoreFixture()
        let profile = localProfile(kind: .lmStudio)
        fixture.model.accounts.save(profile)
        fixture.model.assistantModelLists[profile.id] = listed("stale")

        let form = ProfileFormModel(app: fixture.model, services: services, editing: profile)
        #expect(form.isLocal)
        #expect(!form.offersSource, "an existing profile does not change where it comes from")
        #expect(form.local.kind == .lmStudio)
        #expect(form.local.modelID == "qwen-test")
        #expect(await eventually { form.local.listState == .loaded })

        form.local.setModel("coder")
        form.submit()
        #expect(fixture.model.accounts.account(profile.id)?.defaultModelID == "coder")
        #expect(fixture.model.accounts.account(profile.id)?.localServer == profile.localServer)
        #expect(fixture.model.assistantModelLists[profile.id] == nil, "the old listing is forgotten")
    }

    @Test("a cloud profile's form is as it was")
    func cloudUnchanged() {
        let services = FakeProfileServices()
        let fixture = StoreFixture()
        let cloud = makeTestProfile("Work")
        fixture.model.accounts.save(cloud)
        let form = ProfileFormModel(app: fixture.model, services: services, editing: cloud)
        #expect(!form.isLocal)
        form.submit()
        #expect(fixture.model.accounts.account(cloud.id)?.localServer == nil)
        #expect(fixture.model.accounts.account(cloud.id)?.provider == .anthropic)
        #expect(services.localModelRequests.withLock { $0 }.isEmpty)
    }

    // MARK: Model lists

    @Test("a local profile offers its own model until its server listed more; the server is asked once")
    func modelList() async {
        let fixture = StoreFixture()
        let service = FakeAssistantService()
        fixture.model.assistantService = service
        let profile = localProfile()
        fixture.model.accounts.save(profile)
        #expect(fixture.model.models(for: profile).map(\.id) == ["qwen-test"])

        // The server is down: asked once, not again by itself.
        fixture.model.loadModels(for: profile)
        #expect(await eventually { service.modelRequests == 1 })
        fixture.model.loadModels(for: profile)
        fixture.model.loadModels(for: profile)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(service.modelRequests == 1)
        #expect(fixture.model.models(for: profile).map(\.id) == ["qwen-test"])

        // A picker the user opened asks again.
        service.list(listed("qwen-test", "coder"), for: .claudeCode)
        fixture.model.loadModels(for: profile, again: true)
        #expect(await eventually { fixture.model.models(for: profile).count == 2 })
        #expect(service.modelRequests == 2)
    }

    @Test("a local profile without a model and without a listing offers nothing; a cloud profile its catalog")
    func modelListEdges() {
        let fixture = StoreFixture()
        fixture.model.modelCatalog = ModelCatalog([
            .anthropic: [CatalogModel(id: "claude-opus-5-5", display: "Claude Opus 5.5", short: "Opus 5.5")]
        ])
        #expect(fixture.model.models(for: localProfile(model: nil)).isEmpty)
        #expect(fixture.model.models(for: makeTestProfile("Work")).map(\.id) == ["claude-opus-5-5"])
    }

    @Test("the model choices of a local tab are the server's models, and its account says Local")
    func switching() async throws {
        let fixture = StoreFixture()
        let service = FakeAssistantService()
        service.list(listed("qwen-test", "acme/coder-20b"), for: .claudeCode)
        fixture.model.assistantService = service
        let profile = localProfile()
        let cloud = makeTestProfile("Work")
        fixture.model.accounts.replaceAll([profile, cloud])
        fixture.model.modelCatalog = ModelCatalog([
            .anthropic: [CatalogModel(id: "claude-opus-5-5", display: "Claude Opus 5.5", short: "Opus 5.5")]
        ])
        let group = fixture.model.workspace.createGroup(name: "g")
        let model = ModelRef(id: "qwen-test", displayName: "qwen-test", provider: .local)
        _ = try await fixture.model.sessions.openAgent(profile: profile, model: model, in: group, cwd: home)

        let choices = SwitchingChoices(app: fixture.model)
        #expect(choices.modelChoices().filter { $0.profile?.id == profile.id }.map(\.model.id) == ["qwen-test"])
        #expect(await eventually { choices.modelChoices().filter { $0.profile?.id == profile.id }.count == 2 })
        let local = choices.modelChoices().filter { $0.profile?.id == profile.id }
        #expect(local.map(\.model.id) == ["qwen-test", "acme/coder-20b"])
        #expect(local.allSatisfy { $0.model.provider == .local })
        #expect(local.first?.isCurrent == true)
        // The cloud account of the same CLI is asked on its own (ADR-0038); this fake lists the same for both.
        #expect(await eventually { service.modelRequests == 2 && fixture.model.assistantModelsLoading.isEmpty })
        let offered = choices.modelChoices().filter { $0.profile?.id == cloud.id }
        #expect(offered.count == 2 && offered.allSatisfy { $0.model.provider == .anthropic })
        #expect(service.modelRequests == 2, "building the choices again does not ask again")

        let accounts = choices.accountChoices()
        #expect(accounts.first { $0.profile.id == profile.id }?.usageText == Strings.text("usage.local"))
        #expect(accounts.first { $0.profile.id == cloud.id }?.usageText == nil)
    }

    @Test("the launcher offers a local account's models and starts with the profile's own")
    func launcher() async {
        let fixture = StoreFixture()
        let service = FakeAssistantService()
        service.list(listed("qwen-test", "coder"), for: .claudeCode)
        fixture.model.assistantService = service
        let profile = localProfile(model: "coder")
        fixture.model.accounts.save(profile)
        fixture.model.workspace.createGroup(name: "g")
        let launcher = AgentLauncherModel(app: fixture.model, services: FakeProfileServices())

        launcher.present()
        #expect(launcher.selectedAccountID == profile.id)
        #expect(launcher.selectedModel?.id == "coder")
        #expect(await eventually { launcher.modelChoices.count == 3 })
        #expect(launcher.modelChoices.map(\.id) == [AgentLauncherModel.defaultChoiceID, "qwen-test", "coder"])
        #expect(launcher.selectedModel?.provider == .local)

        // Opening it again asks the server again.
        launcher.present()
        #expect(await eventually { service.modelRequests == 2 })
    }
}
