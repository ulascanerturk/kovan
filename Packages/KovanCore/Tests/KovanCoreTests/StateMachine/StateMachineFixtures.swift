import Foundation

@testable import KovanCore

/// Shared builders for the state machine tests.
enum Fixtures {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let request = ApprovalRequest(id: "req-1", toolName: "Bash", command: "rm -rf build", explanation: "clean")
    static let model = ModelRef(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", provider: .anthropic)

    static let visible = ReduceContext(now: now, isSessionVisible: true, isAppActive: true)
    static let hidden = ReduceContext(now: now, isSessionVisible: false, isAppActive: true)
    static let background = ReduceContext(now: now, isSessionVisible: true, isAppActive: false)

    /// Statuses a process can be in; `exited` is tested separately because it absorbs everything.
    static let liveStatuses = SessionStatus.allCases.filter { $0 != .exited }

    /// A state in `status` with the fields that status implies (a pending approval for `awaitingApproval`).
    static func state(_ status: SessionStatus, turnStartedAt: Date? = nil) -> SessionState {
        SessionState(
            status: status,
            turnStartedAt: turnStartedAt,
            pendingApproval: status == .awaitingApproval ? request : nil
        )
    }

    static func context(at offset: TimeInterval, visible: Bool = true, active: Bool = true) -> ReduceContext {
        ReduceContext(now: now.addingTimeInterval(offset), isSessionVisible: visible, isAppActive: active)
    }
}
