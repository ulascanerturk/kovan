import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Account limits", .timeLimit(.minutes(1)))
@MainActor
struct AccountLimitsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func later(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }

    private func store(_ profiles: AccountProfile...) -> AccountStore {
        let store = AccountStore()
        for profile in profiles { store.save(profile) }
        return store
    }

    @Test("a Claude Code report replaces what was known; a window it no longer names is gone")
    func completeReports() {
        let work = makeTestProfile("Work")
        let store = store(work)
        store.setUsage(
            AccountUsage(windows: [
                UsageWindow(kind: .fiveHour, usedPercent: 29, resetsAt: later(2)),
                UsageWindow(kind: .sevenDay, usedPercent: 51, resetsAt: later(90), scope: "Fable"),
            ]), for: work.id, at: now)
        #expect(store.usage[work.id]?.windows.map(\.reportedAt) == [now, now])

        store.setUsage(
            AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 30, resetsAt: later(2))]), for: work.id,
            at: later(0.1))
        #expect(store.usage[work.id]?.windows.map(\.id) == ["fiveHour"])
        #expect(store.usage[work.id]?.session?.usedPercent == 30)
        #expect(store.usage[work.id]?.reportedAt == later(0.1))
    }

    @Test("Codex reports arrive a set at a time and are merged; an older line read late changes nothing")
    func partialReports() {
        let codex = makeTestProfile("Codex", agent: .codex)
        let store = store(codex)
        let main = AccountUsage(
            windows: [
                UsageWindow(kind: .fiveHour, usedPercent: 17, resetsAt: later(3), reportedAt: later(-0.1)),
                UsageWindow(kind: .sevenDay, usedPercent: 41, resetsAt: later(100), reportedAt: later(-0.1)),
            ], isComplete: false)
        store.setUsage(main, for: codex.id, at: now)
        let extra = AccountUsage(
            windows: [
                UsageWindow(kind: .sevenDay, usedPercent: 3, resetsAt: later(100), scope: "Sol", reportedAt: now)
            ],
            isComplete: false)
        store.setUsage(extra, for: codex.id, at: now)
        #expect(store.usage[codex.id]?.windows.map(\.id) == ["fiveHour", "sevenDay", "sevenDay:Sol"])

        // Another session's rollout, read from its start: a value from yesterday.
        let old = AccountUsage(
            windows: [UsageWindow(kind: .fiveHour, usedPercent: 99, resetsAt: later(3), reportedAt: later(-20))],
            isComplete: false)
        store.setUsage(old, for: codex.id, at: now)
        #expect(store.usage[codex.id]?.session?.usedPercent == 17)
    }

    @Test("a local model server and a profile that is gone take no limits")
    func ignored() {
        var local = makeTestProfile("Yerel", defaultModel: "qwen3-coder")
        local.localServer = LocalModelServer(kind: .ollama)
        let store = store(local)
        let usage = AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 5)])
        store.setUsage(usage, for: local.id, at: now)
        store.setUsage(usage, for: AccountID(), at: now)
        #expect(store.usage.isEmpty)
    }

    @Test("limits are stored as they arrive and come back at the next launch, without what has reset since")
    func persistence() async throws {
        let storage = MemoryStorage()
        let work = makeTestProfile("Work")
        let other = makeTestProfile("Other", agent: .codex)
        await storage.upsert(work)
        await storage.upsert(other)
        let (model, _) = makeModel(storage)
        await model.restore()
        #expect(model.accounts.usage.isEmpty)

        let clock = model.sessions.dependencies.now()
        model.accounts.setUsage(
            AccountUsage(windows: [
                UsageWindow(kind: .fiveHour, usedPercent: 30, resetsAt: clock.addingTimeInterval(3600)),
                UsageWindow(
                    kind: .sevenDay, usedPercent: 51, resetsAt: clock.addingTimeInterval(400_000), scope: "Fable"),
            ]), for: work.id, at: clock)
        await model.sessions.shutdown()
        #expect(await storage.usage[work.id]?.windows.count == 2)

        // The next launch, two hours later: the session window has started over.
        await storage.saveUsage(
            AccountUsage(windows: [
                UsageWindow(
                    kind: .fiveHour, usedPercent: 30, resetsAt: clock.addingTimeInterval(-60), reportedAt: clock),
                UsageWindow(
                    kind: .sevenDay, usedPercent: 51, resetsAt: clock.addingTimeInterval(400_000), scope: "Fable",
                    reportedAt: clock),
            ]), for: work.id)
        await storage.saveUsage(
            AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 9, resetsAt: clock.addingTimeInterval(-1))]
            ),
            for: other.id)
        let (next, _) = makeModel(storage)
        await next.restore()
        #expect(next.accounts.usage[work.id]?.windows.map(\.id) == ["sevenDay:Fable"])
        #expect(next.accounts.usage[other.id] == nil, "nothing of it still holds")

        next.accounts.remove(work.id)
        await next.sessions.shutdown()
        #expect(await storage.usage[work.id] == nil)
    }

    @Test("the window lists the accounts with plan limits, in the order of the account list")
    func entries() {
        let fixture = StoreFixture()
        let subscription = makeTestProfile("Abonelik")
        var apiKey = makeTestProfile("Anahtar", letter: "K")
        apiKey.secretRefs = ["ANTHROPIC_API_KEY": KeychainRef(service: "app.kovan.test", account: "anahtar")]
        var gateway = makeTestProfile("Ağ geçidi", letter: "G")
        gateway.secretRefs = ["ANTHROPIC_API_KEY": KeychainRef(service: "app.kovan.test", account: "gecit")]
        var local = makeTestProfile("Yerel", defaultModel: "qwen3-coder")
        local.localServer = LocalModelServer(kind: .ollama)
        let codex = makeTestProfile("Codex", agent: .codex)
        for profile in [subscription, apiKey, gateway, local, codex] { fixture.model.accounts.save(profile) }
        // A gateway reports a spending limit for an API-key account: it has something to show.
        fixture.model.accounts.setUsage(
            AccountUsage(windows: [UsageWindow(kind: .spendLimit, usedPercent: 12)]), for: gateway.id)

        let model = AccountLimitsModel(app: fixture.model)
        #expect(model.entries.map(\.account.displayName) == ["Abonelik", "Ağ geçidi", "Codex"])
        #expect(model.entries.map { $0.usage != nil } == [false, true, false])
        #expect(AccountLimitsView.height(of: model.entries) > 0)
    }

    @Test("the window opens from the palette and the sidebar's callback, and closes with esc or return")
    func openAndClose() {
        let fixture = StoreFixture()
        var opened = 0
        fixture.model.onOpenAccountLimits = { opened += 1 }
        let palette = PaletteModel(app: fixture.model)
        let command = CommandItemSource(app: fixture.model).items().first { $0.action == .command(.openAccountLimits) }
        #expect(command != nil)
        palette.present()
        if let command { palette.run(command.id) }
        #expect(opened == 1)

        let model = AccountLimitsModel(app: fixture.model)
        var dismissed = 0
        model.onDismiss = { dismissed += 1 }
        #expect(!model.handleKey(.escape) || dismissed == 0, "closing a window that is not open does nothing")
        model.present()
        #expect(model.isPresented)
        #expect(!model.handleKey(.down))
        #expect(model.handleKey(.escape))
        #expect(!model.isPresented && dismissed == 1)
        model.present()
        #expect(model.handleKey(.return) && dismissed == 2)
    }

    @Test("the diagnostic bundle names the windows an account's CLI reports, not how full they are")
    func diagnostics() async {
        let fixture = StoreFixture()
        let work = makeTestProfile("Work")
        fixture.model.accounts.save(work)
        fixture.model.accounts.save(makeTestProfile("Codex", agent: .codex))
        fixture.model.accounts.setUsage(
            AccountUsage(windows: [
                UsageWindow(kind: .sevenDay, usedPercent: 51, scope: "Fable"),
                UsageWindow(kind: .fiveHour, usedPercent: 30),
            ]), for: work.id)
        let report = await fixture.model.diagnosticReport()
        #expect(report.accounts.map(\.limits) == [["fiveHour", "sevenDay:Fable"], []])
        let text = await fixture.model.diagnosticText()
        #expect(text.contains("· limits reported fiveHour, sevenDay:Fable"))
        #expect(text.contains("· limits reported none"))
        #expect(!text.contains("51") && !text.contains("30 "))
    }
}
