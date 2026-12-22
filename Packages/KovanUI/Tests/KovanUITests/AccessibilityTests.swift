import Foundation
import KovanCore
import Testing

@testable import KovanUI

@MainActor
private final class RecordingAnnouncer: AccessibilityAnnouncing {
    private(set) var said: [String] = []
    private(set) var urgent: [Bool] = []

    func announce(_ text: String, isUrgent: Bool) {
        said.append(text)
        urgent.append(isUrgent)
    }
}

@Suite("Accessibility: announcements and labels")
@MainActor
struct AccessibilityTests {
    private let fixture = StoreFixture()
    private let announcer = RecordingAnnouncer()
    private var model: AppModel { fixture.model }
    private let request = ApprovalRequest(
        id: "r1", toolName: "Bash", command: "rm -rf secret-folder", explanation: "Deletes a folder")

    init() { fixture.model.announcer = announcer }

    private func openAgent() async throws -> SessionID {
        let profile = AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "account.teal", provider: .anthropic,
            agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/work"))
        let id = try await model.sessions.openAgent(
            profile: profile, model: nil, in: model.workspace.createGroup(name: "g"),
            cwd: URL(fileURLWithPath: "/tmp/kovan-tests/checkout"))
        model.sessions.apply(
            .sessionStarted(agentSessionID: nil, model: nil, source: .startup), from: .claudeCode, to: id)
        model.sessions.rename(id, to: "Checkout")
        return id
    }

    @Test("a session that waits or fails is announced by name and state, without the command")
    func announces() async throws {
        let id = try await openAgent()
        #expect(announcer.said.isEmpty)
        let session = try #require(model.sessions.sessions[id])
        let working = SessionState(status: .running)
        var approval = SessionState(status: .awaitingApproval)
        approval.pendingApproval = request
        model.announceAttention(id, from: working, to: approval)
        model.announceAttention(id, from: working, to: SessionState(status: .awaitingInput))
        model.announceAttention(id, from: working, to: SessionState(status: .failed))
        #expect(
            announcer.said
                == ["attention.approval", "attention.input", "attention.failed"].map {
                    "\(session.meta.title), \(Strings.text($0))"
                })
        #expect(announcer.urgent == [true, true, false])
        #expect(!announcer.said.joined().contains("secret-folder") && !announcer.said.joined().contains("Bash"))
    }

    @Test("a second request is announced again; the same one, a finished turn and a running session are not")
    func onlyNews() async throws {
        let id = try await openAgent()
        var first = SessionState(status: .awaitingApproval)
        first.pendingApproval = request
        var second = first
        second.pendingApproval = ApprovalRequest(id: "r2", toolName: "Bash", command: "ls", explanation: nil)
        model.announceAttention(id, from: first, to: first)
        #expect(announcer.said.isEmpty)
        model.announceAttention(id, from: first, to: second)
        #expect(announcer.said.count == 1)
        var finished = SessionState(status: .completed)
        finished.hasUnreadCompletion = true
        model.announceAttention(id, from: second, to: finished)
        model.announceAttention(id, from: finished, to: SessionState(status: .running))
        #expect(announcer.said.count == 1)
    }

    @Test("the store's transitions reach the announcer")
    func wired() async throws {
        let id = try await openAgent()
        model.sessions.apply(.approvalRequested(request), from: .claudeCode, to: id)
        #expect(announcer.said.count == 1)
    }

    @Test("a session says name, account, model and state")
    func sessionLabel() async throws {
        let id = try await openAgent()
        let session = try #require(model.sessions.sessions[id])
        session.meta.modelDisplayName = "Claude Opus 5.5"
        let account = AccountProfile(
            id: AccountID(), displayName: "Şirket", badgeLetter: "Ş", colorToken: "account.teal", provider: .anthropic,
            agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/s"))
        #expect(
            SessionAccessibility.label(of: session, account: account)
                == [
                    "Checkout", Strings.format("a11y.account", "Şirket"), "Claude Opus 5.5",
                    Strings.text(session.status.labelKey),
                ].joined(separator: ", "))
    }

    @Test("the palette says where the arrow keys moved the highlight")
    func paletteSelection() throws {
        let palette = PaletteModel(app: model)
        palette.present(scope: .all)
        palette.moveSelection(by: 1)
        let selected = try #require(palette.rows.first { $0.id == palette.selectedID })
        #expect(announcer.said == [selected.item.accessibilityLabel])
        // The pointer says nothing: whoever uses it sees the row.
        palette.select(try #require(palette.rows.last).id)
        #expect(announcer.said.count == 1)
    }

    @Test("every account colour has a name in the catalog")
    func colorNames() {
        for token in KovanColor.accountTokens {
            let key = "a11y.color." + token.replacingOccurrences(of: "account.", with: "")
            #expect(Strings.text(key) != key, "\(key)")
        }
    }
}
