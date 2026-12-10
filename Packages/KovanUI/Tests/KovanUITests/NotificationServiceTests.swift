import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Notifications and attention marks")
@MainActor
struct NotificationServiceTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests/checkout")
    private let request = ApprovalRequest(
        id: "r1", toolName: "Bash", command: "rm -rf secret-folder", explanation: "Deletes a folder")

    @MainActor
    private struct Harness {
        let fixture = StoreFixture()
        let notifier = RecordingNotifier()
        let service: NotificationService
        var sessions: SessionStore { fixture.model.sessions }

        init(sound: Bool = false) {
            service = NotificationService(
                sessions: fixture.model.sessions, workspace: fixture.model.workspace, notifier: notifier,
                approvalSoundEnabled: { sound })
        }
    }

    private func profile(_ name: String) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: String(name.prefix(1)), colorToken: "teal",
            provider: .anthropic, agent: .claudeCode,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/\(name)"))
    }

    /// Opens an idle agent session; the session is focused until another one is opened.
    private func openAgent(_ harness: Harness, name: String = "Work", in group: GroupID? = nil) async throws
        -> SessionID
    {
        let group = group ?? harness.fixture.model.workspace.createGroup(name: "g-\(name)")
        let id = try await harness.sessions.openAgent(profile: profile(name), model: nil, in: group, cwd: home)
        harness.sessions.apply(
            .sessionStarted(agentSessionID: nil, model: nil, source: .startup), from: .claudeCode, to: id)
        return id
    }

    /// Opens a shell tab in a new group so that the previously focused session is out of sight.
    private func moveAway(_ harness: Harness) async throws -> SessionID {
        let group = harness.fixture.model.workspace.createGroup(name: "elsewhere")
        return try await harness.sessions.openShell(in: group, cwd: home)
    }

    private func mark(_ harness: Harness, _ id: SessionID) -> AttentionMark? {
        harness.sessions.sessions[id].flatMap { AttentionMark($0) }
    }

    @Test("an approval on a hidden session raises its mark but, with the app active, no notification or Dock badge")
    func hiddenApproval() async throws {
        let harness = Harness(sound: true)
        let id = try await openAgent(harness)
        _ = try await moveAway(harness)

        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: id)

        #expect(mark(harness, id) == .awaitingApproval)
        #expect(harness.notifier.posted.isEmpty)
        #expect(harness.notifier.dockBadge == 0)
        #expect(harness.notifier.soundCount == 1)
    }

    @Test("the approval sound stays silent unless the setting is on")
    func soundSetting() async throws {
        let harness = Harness(sound: false)
        let id = try await openAgent(harness)
        _ = try await moveAway(harness)

        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: id)

        #expect(harness.notifier.soundCount == 0)
    }

    @Test("an approval while the app is in the background posts a notification and sets the Dock badge to 1")
    func backgroundApproval() async throws {
        let harness = Harness()
        let id = try await openAgent(harness, name: "Work")
        harness.fixture.appActivity.isActive = false

        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: id)

        let notification = try #require(harness.notifier.posted.first)
        #expect(notification.sessionID == id)
        #expect(notification.kind == .approvalRequested)
        #expect(notification.body.contains("Bash"))
        // Neither the command nor the explanation leaves the window.
        #expect(!notification.title.contains("secret"))
        #expect(!notification.body.contains("secret"))
        #expect(harness.notifier.dockBadge == 1)
        #expect(harness.service.dockBadgeCount == 1)
    }

    @Test("two sessions waiting in the background make the Dock badge 2; deciding or looking lowers it")
    func twoWaiting() async throws {
        let harness = Harness()
        let first = try await openAgent(harness, name: "One")
        let second = try await openAgent(harness, name: "Two")
        harness.fixture.appActivity.isActive = false

        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: first)
        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: second)
        #expect(harness.notifier.dockBadge == 2)

        // The agent went on without the card (the user answered in the terminal).
        harness.sessions.apply(.promptSubmitted(text: "go on"), from: .claudeCode, to: first)
        #expect(harness.notifier.dockBadge == 1)
        #expect(mark(harness, first) == nil)

        // Looking at the other one counts as seen.
        harness.sessions.focus(second)
        #expect(harness.notifier.dockBadge == 0)
    }

    @Test("the app becoming active clears the Dock badge")
    func becomingActive() async throws {
        let harness = Harness()
        let id = try await openAgent(harness)
        harness.fixture.appActivity.isActive = false
        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: id)
        #expect(harness.notifier.dockBadge == 1)

        harness.service.appDidBecomeActive()

        #expect(harness.notifier.dockBadge == 0)
        #expect(harness.service.dockBadgeCount == 0)
    }

    @Test("closing a session that waits removes it from the Dock badge")
    func closingWaitingSession() async throws {
        let harness = Harness()
        let id = try await openAgent(harness)
        harness.fixture.appActivity.isActive = false
        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: id)
        #expect(harness.notifier.dockBadge == 1)

        await harness.sessions.close(id)
        await harness.fixture.settle()

        #expect(harness.notifier.dockBadge == 0)
    }

    @Test("a completion while hidden leaves an unread mark that focusing clears")
    func unreadMark() async throws {
        let harness = Harness()
        let id = try await openAgent(harness)
        harness.sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: id)
        _ = try await moveAway(harness)

        harness.sessions.apply(.turnCompleted, from: .claudeCode, to: id)
        #expect(mark(harness, id) == .unreadCompletion)
        #expect(harness.notifier.posted.isEmpty)

        harness.sessions.focus(id)
        #expect(mark(harness, id) == nil)
        #expect(harness.sessions.sessions[id]?.state.hasUnreadCompletion == false)
    }

    @Test("a completion in the background notifies only after a turn of at least 30 seconds")
    func completionThreshold() async throws {
        let harness = Harness()
        let id = try await openAgent(harness)
        harness.fixture.appActivity.isActive = false

        harness.sessions.apply(.promptSubmitted(text: "short"), from: .claudeCode, to: id)
        harness.fixture.clock.advance(5)
        harness.sessions.apply(.turnCompleted, from: .claudeCode, to: id)
        #expect(harness.notifier.posted.isEmpty)

        harness.sessions.apply(.promptSubmitted(text: "long"), from: .claudeCode, to: id)
        harness.fixture.clock.advance(45)
        harness.sessions.apply(.turnCompleted, from: .claudeCode, to: id)
        #expect(harness.notifier.posted.map(\.kind) == [.completed])
    }

    @Test("a failure is a mark when hidden, a notification in the background and an inline line when visible")
    func failures() async throws {
        let harness = Harness()
        let id = try await openAgent(harness)
        harness.sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: id)

        // Visible: inline, with the agent's message.
        harness.sessions.apply(.turnFailed(message: "Rate limit"), from: .claudeCode, to: id)
        #expect(harness.sessions.sessions[id]?.failureMessage == "Rate limit")
        #expect(mark(harness, id) == nil)
        #expect(harness.notifier.posted.isEmpty)

        // The next turn clears the line.
        harness.sessions.apply(.promptSubmitted(text: "again"), from: .claudeCode, to: id)
        #expect(harness.sessions.sessions[id]?.failureMessage == nil)

        // Hidden: a mark.
        _ = try await moveAway(harness)
        harness.sessions.apply(.turnFailed(message: nil), from: .claudeCode, to: id)
        #expect(mark(harness, id) == .failed)

        // Background: a notification.
        harness.sessions.apply(.promptSubmitted(text: "once more"), from: .claudeCode, to: id)
        harness.fixture.appActivity.isActive = false
        harness.sessions.apply(.turnFailed(message: nil), from: .claudeCode, to: id)
        #expect(harness.notifier.posted.map(\.kind) == [.failed])
    }

    @Test("nothing is posted for a session the user is looking at")
    func visibleSession() async throws {
        let harness = Harness(sound: true)
        let id = try await openAgent(harness)

        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: id)
        harness.sessions.apply(.awaitingInput(message: nil), from: .claudeCode, to: id)

        #expect(harness.notifier.posted.isEmpty)
        #expect(harness.notifier.dockBadge == 0)
        #expect(harness.notifier.soundCount == 0)
        #expect(mark(harness, id) == nil)
    }

    @Test("a group header takes the strongest mark of its sessions and counts approvals")
    func groupAttention() async throws {
        let harness = Harness()
        let group = harness.fixture.model.workspace.createGroup(name: "shared")
        let one = try await openAgent(harness, name: "One", in: group)
        let two = try await openAgent(harness, name: "Two", in: group)
        let three = try await openAgent(harness, name: "Three", in: group)
        _ = try await moveAway(harness)

        let all = { harness.sessions.sessions(in: group) }
        #expect(GroupAttention(all()).mark == nil)

        harness.sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: one)
        harness.sessions.apply(.turnCompleted, from: .claudeCode, to: one)
        #expect(GroupAttention(all()).mark == .unreadCompletion)

        harness.sessions.apply(.turnFailed(message: nil), from: .claudeCode, to: two)
        #expect(GroupAttention(all()).mark == .failed)

        harness.sessions.apply(.promptSubmitted(text: "retry"), from: .claudeCode, to: two)
        harness.sessions.apply(.awaitingInput(message: nil), from: .claudeCode, to: two)
        #expect(GroupAttention(all()).mark == .awaitingInput)

        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: three)
        harness.sessions.apply(.approvalRequested(request), from: .claudeCode, to: one)
        let attention = GroupAttention(all())
        #expect(attention.mark == .awaitingApproval)
        #expect(attention.approvalCount == 2)
    }

    @Test("a click on a notification expands the collapsed group and focuses the session")
    func notificationClick() async throws {
        let harness = Harness()
        let group = harness.fixture.model.workspace.createGroup(name: "ops")
        let id = try await openAgent(harness, in: group)
        let other = try await moveAway(harness)
        harness.fixture.model.workspace.toggleCollapsed(group)
        #expect(harness.fixture.model.workspace.group(group)?.isCollapsed == true)
        #expect(harness.sessions.activeSessionID == other)

        harness.notifier.click(id)

        #expect(harness.fixture.model.workspace.group(group)?.isCollapsed == false)
        #expect(harness.sessions.activeSessionID == id)
    }

    @Test("a click for a session that is gone does nothing")
    func staleClick() async throws {
        let harness = Harness()
        let id = try await moveAway(harness)

        harness.notifier.click(SessionID(raw: UUID()))

        #expect(harness.sessions.activeSessionID == id)
    }
}
