import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Agent launcher with profiles that have no adapter")
@MainActor
struct LauncherUnsupportedTests {
    private let codex = makeTestProfile("Codex", agent: .codex)
    private let claude = makeTestProfile("Work")

    private func launcher(_ profiles: [AccountProfile]) -> AgentLauncherModel {
        let fixture = StoreFixture()
        for profile in profiles { fixture.model.accounts.save(profile) }
        fixture.model.workspace.createGroup(name: "alpha")
        return AgentLauncherModel(app: fixture.model, services: FakeProfileServices())
    }

    @Test("the initial selection skips a profile without an adapter")
    func initialSelection() {
        let model = launcher([codex, claude])
        model.present()

        #expect(model.selectedAccountID == claude.id)
        #expect(model.isSupported(claude))
        #expect(!model.isSupported(codex))
        #expect(model.canStart)
    }

    @Test("a profile without an adapter cannot be selected or started")
    func refused() {
        let model = launcher([claude, codex])
        model.present()
        model.selectAccount(codex.id)

        #expect(model.selectedAccountID == claude.id)
        // Arrow keys step over it as well.
        model.focus(.account)
        _ = model.handleKey(.down)
        #expect(model.selectedAccountID == claude.id)
    }

    @Test("with only unsupported profiles nothing is selected and start does nothing")
    func onlyUnsupported() {
        let model = launcher([codex])
        model.present()

        #expect(model.selectedAccountID == nil)
        #expect(!model.canStart)
        #expect(model.start() == nil)
    }
}
