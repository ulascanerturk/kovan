import Foundation
import KovanAgents
import KovanCore
import Testing
import os

@testable import KovanUI

/// Answers with a fixed report per account and records who was asked.
final class FakeUsageService: AccountUsageAsking {
    private struct State {
        var reports: [AccountID: AccountUsage] = [:]
        var asked: [AccountID] = []
        var running = 0
        var mostRunning = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var asked: [AccountID] { state.withLock { $0.asked } }
    var mostRunning: Int { state.withLock { $0.mostRunning } }

    func report(_ usage: AccountUsage, for id: AccountID) { state.withLock { $0.reports[id] = usage } }

    func usage(of profile: AccountProfile) async -> AccountUsage? {
        state.withLock { state in
            state.asked.append(profile.id)
            state.running += 1
            state.mostRunning = max(state.mostRunning, state.running)
        }
        await Task.yield()
        return state.withLock { state in
            state.running -= 1
            return state.reports[profile.id]
        }
    }
}

@Suite("Asking an account's CLI for models and limits", .timeLimit(.minutes(1)))
@MainActor
struct AccountQueryTests {
    private let fixture = StoreFixture()
    private let service = FakeUsageService()
    private var model: AppModel { fixture.model }

    init() {
        fixture.model.usageService = service
    }

    private func save(_ profiles: AccountProfile...) {
        for profile in profiles { model.accounts.save(profile) }
    }

    private func settled() async {
        #expect(await eventually { model.usageAsking.isEmpty && model.usageLoop == nil })
    }

    private var fable: UsageWindow { UsageWindow(kind: .sevenDay, usedPercent: 61, scope: "Fable") }

    @Test("accounts without a session get their limits, one after the other; key and local accounts are not asked")
    func withoutSession() async {
        let work = makeTestProfile("Work")
        let codex = makeTestProfile("Codex", agent: .codex)
        var key = makeTestProfile("Key", letter: "K")
        key.secretRefs = ["ANTHROPIC_API_KEY": KeychainRef(service: "app.kovan.test", account: "key")]
        var local = makeTestProfile("Yerel", defaultModel: "qwen3-coder")
        local.localServer = LocalModelServer(kind: .ollama)
        save(work, codex, key, local)
        service.report(AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 4), fable]), for: work.id)

        model.refreshUsage()
        #expect(model.usageAsking == [work.id, codex.id])
        await settled()
        #expect(service.asked == [work.id, codex.id])
        #expect(service.mostRunning == 1)
        #expect(model.accounts.usage[work.id]?.windows.map(\.id) == ["fiveHour", "sevenDay:Fable"])
        #expect(model.accounts.usage[codex.id] == nil, "signed out: nothing is shown as known")
    }

    @Test("an account is asked again after five minutes, or one when the user opens the window")
    func intervals() async {
        let work = makeTestProfile("Work")
        save(work)
        model.refreshUsage()
        await settled()
        fixture.clock.advance(59)
        model.refreshUsage(onRequest: true)
        #expect(service.asked.count == 1)
        fixture.clock.advance(2)
        let window = AccountLimitsModel(app: model)
        window.present()
        #expect(window.entries.map(\.isAsking) == [true])
        await settled()
        #expect(service.asked.count == 2)
        fixture.clock.advance(299)
        model.refreshUsage()
        #expect(service.asked.count == 2)
        fixture.clock.advance(1)
        model.refreshUsage()
        await settled()
        #expect(service.asked.count == 3)
    }

    @Test("a turn's end asks for its account, and the status line's report leaves the model's limit alone")
    func turnEnd() async throws {
        let work = makeTestProfile("Work")
        save(work, makeTestProfile("Other", letter: "O"))
        service.report(AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 4), fable]), for: work.id)
        let group = model.workspace.createGroup(name: "g")
        let id = try await model.sessions.openAgent(
            profile: work, model: nil, in: group, cwd: FileManager.default.temporaryDirectory)
        model.sessions.apply(.turnCompleted, from: .claudeCode, to: id)
        await settled()
        #expect(service.asked == [work.id])

        model.sessions.apply(
            .accountUsageUpdated(
                AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 7)], isComplete: false)),
            from: .claudeCode, to: id)
        #expect(model.accounts.usage[work.id]?.windows.map(\.id) == ["fiveHour", "sevenDay:Fable"])
        #expect(model.accounts.usage[work.id]?.session?.usedPercent == 7)
    }

    @Test("without a service nothing is asked")
    func noService() {
        model.usageService = nil
        save(makeTestProfile("Work"))
        model.refreshUsage(onRequest: true)
        #expect(model.usageAsking.isEmpty)
    }

    // MARK: Models

    @Test("the model menus of a tab show what the account's CLI lists, and ask again after an hour")
    func modelChoices() async throws {
        let assistant = FakeAssistantService()
        model.assistantService = assistant
        model.modelCatalog = ModelCatalog([
            .anthropic: [CatalogModel(id: "claude-opus-5-5", display: "Claude Opus 5.5", short: "Opus 5.5")]
        ])
        let work = makeTestProfile("Work")
        save(work)
        let group = model.workspace.createGroup(name: "g")
        let id = try await model.sessions.openAgent(
            profile: work, model: nil, in: group, cwd: FileManager.default.temporaryDirectory)
        model.sessions.focus(id)
        let choices = SwitchingChoices(app: model)

        // The CLI does not answer: the catalog stands in, and showing the menu again does not ask again.
        #expect(choices.modelChoices().map(\.model.id) == ["claude-opus-5-5"])
        #expect(await eventually { assistant.modelRequests == 1 && model.assistantModelsLoading.isEmpty })
        _ = choices.modelChoices()
        #expect(model.assistantModelsLoading.isEmpty)

        fixture.clock.advance(AccountQueryInterval.failedModels)
        assistant.list(
            [CatalogModel(id: "claude-fable-5-2", display: "Claude Fable 5.2", short: "Fable 5.2")], for: .claudeCode)
        _ = choices.modelChoices()
        #expect(await eventually { choices.modelChoices().map(\.model.id) == ["claude-fable-5-2"] })
        #expect(assistant.modelRequests == 2)
        #expect(model.resolveModel("fable", for: work)?.id == "claude-fable-5-2")

        fixture.clock.advance(AccountQueryInterval.models - 1)
        _ = choices.modelChoices()
        #expect(model.assistantModelsLoading.isEmpty)
        fixture.clock.advance(1)
        _ = choices.modelChoices()
        #expect(await eventually { assistant.modelRequests == 3 })
    }
}
