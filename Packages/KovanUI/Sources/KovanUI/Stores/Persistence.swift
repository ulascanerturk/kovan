import Foundation
import KovanCore

/// The repositories the stores write through. `App/` builds the concrete ones (ADR-0009).
public struct PersistencePorts: Sendable {
    /// Workspace, tab groups and pane layout.
    public var workspace: any WorkspaceRepository
    /// Session metadata.
    public var sessions: any SessionRepository
    /// Account profiles.
    public var accounts: any AccountRepository
    /// Remote machine profiles (ADR-0035); nil keeps them in memory.
    public var remoteHosts: (any RemoteHostRepository)?
    /// The autopilot's decision log (ADR-0036 item 11); nil keeps none.
    public var decisionLog: (any AutopilotDecisionLog)?

    /// Creates the set of repositories.
    public init(
        workspace: any WorkspaceRepository,
        sessions: any SessionRepository,
        accounts: any AccountRepository,
        remoteHosts: (any RemoteHostRepository)? = nil,
        decisionLog: (any AutopilotDecisionLog)? = nil
    ) {
        self.workspace = workspace
        self.sessions = sessions
        self.accounts = accounts
        self.remoteHosts = remoteHosts
        self.decisionLog = decisionLog
    }
}

/// Runs repository writes one after another, in the order the stores issued them.
///
/// A store mutates its state synchronously and hands the write over; a failed write is reported
/// through `onError` and never blocks the UI.
@MainActor
final class PersistenceWriter {
    private var tail: Task<Void, Never>?
    var onError: (@MainActor (any Error) -> Void)?

    func write(_ operation: @escaping @Sendable () async throws -> Void) {
        let previous = tail
        tail = Task { [weak self] in
            await previous?.value
            do {
                try await operation()
            } catch {
                self?.onError?(error)
            }
        }
    }

    /// Waits until every write issued so far has finished.
    func drain() async {
        await tail?.value
    }
}
