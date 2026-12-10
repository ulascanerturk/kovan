import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Account profiles screen")
@MainActor
struct AccountsScreenModelTests {
    private let services = FakeProfileServices()
    private let fixture = StoreFixture()
    private let work = makeTestProfile("Work")

    private func screen() -> AccountsScreenModel {
        fixture.model.accounts.save(work)
        return AccountsScreenModel(app: fixture.model, services: services)
    }

    @Test("a connection test shows the version the CLI printed")
    func connectionTest() async {
        let screen = screen()
        services.setVersion(.version("2.1.339 (Claude Code)"))
        let task = screen.testConnection(work)
        #expect(screen.testing.contains(work.id))
        await task.value
        #expect(screen.versionResults[work.id] == .version("2.1.339 (Claude Code)"))
        #expect(screen.testing.isEmpty)
    }

    @Test("a CLI that is not installed is reported as not found")
    func notFound() async {
        let screen = screen()
        services.setVersion(.notFound)
        await screen.testConnection(work).value
        #expect(screen.versionResults[work.id] == .notFound)
    }

    @Test("removing a profile removes its hooks and Keychain entries but keeps its directory")
    func removeKeepsDirectory() {
        let screen = screen()
        screen.beginRemove(work)
        #expect(screen.removal?.deletesDirectory == false)
        screen.confirmRemoval()

        #expect(fixture.model.accounts.accounts.isEmpty)
        #expect(services.calls == [.uninstallHooks(work.id), .deleteSecrets(work.id)])
        #expect(screen.removal == nil)
        #expect(fixture.model.lastError == nil)
    }

    @Test("the directory is deleted only after its own explicit choice")
    func removeDeletesDirectory() {
        let screen = screen()
        screen.beginRemove(work)
        screen.setRemovalDeletesDirectory(true)
        screen.confirmRemoval()
        #expect(services.calls.last == .removeDirectory(work.id))
    }

    @Test("a linked account's directory is never deleted: removal takes Kovan's hooks out and leaves the rest")
    func removeLinkedAccount() {
        let linked = AccountProfile(
            id: AccountID(), displayName: "Linked", badgeLetter: "L", colorToken: "account.teal",
            provider: .anthropic, agent: .claudeCode, planLabel: "work@example.com",
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/home/.claude-work"))
        fixture.model.accounts.save(linked)
        let screen = screen()
        #expect(!screen.ownsDirectory(of: linked))
        #expect(screen.ownsDirectory(of: work))

        screen.beginRemove(linked)
        // Even if the choice were set, the directory is the user's own.
        screen.setRemovalDeletesDirectory(true)
        screen.confirmRemoval()

        #expect(services.calls.contains(.uninstallHooks(linked.id)))
        #expect(!services.calls.contains(.removeDirectory(linked.id)))
        #expect(!fixture.model.accounts.accounts.contains(linked))
    }

    @Test("cancelling a removal changes nothing")
    func cancelRemoval() {
        let screen = screen()
        screen.beginRemove(work)
        screen.cancelRemoval()
        #expect(screen.removal == nil)
        #expect(fixture.model.accounts.accounts.count == 1)
        #expect(services.calls.isEmpty)
    }

    @Test("a cleanup that fails is reported, and the profile is removed anyway")
    func removalFailure() {
        services.fail("uninstall")
        let screen = screen()
        screen.beginRemove(work)
        screen.confirmRemoval()
        #expect(fixture.model.accounts.accounts.isEmpty)
        #expect(fixture.model.lastError?.contains("fake failure") == true)
        #expect(services.calls.contains(.deleteSecrets(work.id)), "later steps still run")
    }

    @Test("the number of open tabs of the account is known for the removal warning")
    func openTabs() async throws {
        let screen = screen()
        let group = fixture.model.workspace.createGroup(name: "g")
        try await fixture.model.sessions.openAgent(
            profile: work, model: nil, in: group, cwd: URL(fileURLWithPath: "/tmp/kovan-tests/x"))
        #expect(screen.openSessionCount(of: work) == 1)
    }

    @Test("esc steps back: review, then the fields, then the list, then closes")
    func escapeSteps() {
        let screen = screen()
        var dismissed = 0
        screen.onDismiss = { dismissed += 1 }

        screen.beginCreate()
        screen.form?.setName("Home")
        screen.form?.submit()
        guard case .review = screen.form?.step else {
            Issue.record("expected the review step")
            return
        }
        #expect(screen.handleKey(.escape))
        #expect(screen.form?.step == .details)
        #expect(screen.handleKey(.escape))
        #expect(screen.form == nil)
        #expect(dismissed == 0)
        #expect(screen.handleKey(.escape))
        #expect(dismissed == 1)
    }

    @Test("esc on the removal confirmation returns to the list")
    func escapeRemoval() {
        let screen = screen()
        screen.beginRemove(work)
        #expect(screen.handleKey(.escape))
        #expect(screen.removal == nil)
    }

    @Test("closing the screen forgets a key that was typed but not saved")
    func closingForgetsSecret() throws {
        let screen = screen()
        screen.beginCreate()
        let form = try #require(screen.form)
        form.setAPIKey("sk-ant-unsaved")
        screen.dismiss()
        #expect(form.apiKey.isEmpty)
        #expect(screen.form == nil)
    }

    @Test("a sign-in session opens an agent tab with the profile and closes the screen")
    func loginSession() async throws {
        let screen = screen()
        fixture.model.workspace.createGroup(name: "g")
        var dismissed = false
        screen.onDismiss = { dismissed = true }
        await screen.openLoginSession(work).value

        let request = try #require(fixture.agents.requests.first)
        #expect(request.profile.id == work.id)
        #expect(request.model == nil)
        #expect(dismissed)
    }

    @Test("a profile created through the form is offered a sign-in session")
    func createThenLogin() async throws {
        let screen = AccountsScreenModel(app: fixture.model, services: services)
        fixture.model.workspace.createGroup(name: "g")
        screen.beginCreate()
        let form = try #require(screen.form)
        form.setName("Home")
        form.submit()
        form.approveAndInstall()
        guard case .saved(let profile) = form.step else {
            Issue.record("expected the saved step")
            return
        }
        await screen.openLoginSession(profile).value
        #expect(fixture.agents.requests.first?.profile.id == profile.id)
    }
}
