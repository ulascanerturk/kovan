import Foundation
import KovanCore
import KovanTerminal

/// A reconnect that waits its turn (ADR-0035). In memory only.
public struct PendingReconnect: Equatable, Sendable {
    /// The attempt's number, the first one being 1.
    public var attempt: Int
    /// The most attempts in a row.
    public var maxAttempts: Int
    /// When the attempt starts.
    public var startsAt: Date
}

/// Tabs opened with a remote machine profile (ADR-0035): the tab's process is the user's `ssh`.
extension SessionStore {
    /// Opens a tab that connects to a remote machine and, unless told not to, focuses it.
    @discardableResult
    public func openRemote(_ host: RemoteHost, in group: GroupID, focusing: Bool = true) async throws -> SessionID {
        let id = SessionID(raw: UUID())
        let now = dependencies.now()
        let meta = SessionMeta(
            id: id,
            groupID: group,
            title: host.displayName,
            // The remote machine's name is the profile's; a title the remote shell sets must not replace it.
            titleIsUserSet: true,
            workingDirectory: FileManager.default.homeDirectoryForCurrentUser,
            agent: .none,
            remoteHostID: host.id,
            purpose: .shell,
            status: .starting,
            sortIndex: (sessions(in: group).map(\.meta.sortIndex).max() ?? -1) + 1,
            createdAt: now,
            lastActivityAt: now
        )
        let runtime = makeRuntime(meta)
        onSessionAdded?(meta.id)
        persist(runtime)
        if focusing { focus(meta.id) }
        runtime.isStarting = true
        defer { runtime.isStarting = false }
        do {
            try await start(runtime, dependencies.remoteSpec(id, host))
            noteConnecting(to: host, in: runtime)
        } catch {
            // The tab stays, ended, so the connection can be tried again.
            if sessions[id] === runtime { reduce(runtime, .processExited(exitCode: nil)) }
            throw error
        }
        return meta.id
    }

    /// The profile of a session opened with one, or nil when the session has none or the profile is gone.
    public func remoteHost(of id: SessionID) -> RemoteHost? {
        sessions[id]?.meta.remoteHostID.flatMap { remoteHost?($0) }
    }

    /// Whether a session was opened with a remote machine profile.
    public func isRemote(_ id: SessionID) -> Bool {
        sessions[id]?.meta.remoteHostID != nil
    }

    /// The open sessions of a profile, in sidebar order of their creation.
    public func sessions(of host: RemoteHostID) -> [SessionRuntime] {
        sessions.values.filter { $0.meta.remoteHostID == host }.sorted { $0.meta.createdAt < $1.meta.createdAt }
    }

    /// The machine of a profile's tab is known from the profile: the foreground watcher sees no `ssh`
    /// *command* in a tab whose own process is `ssh`. The explorer asks before it lists (ADR-0016).
    func noteConnecting(to host: RemoteHost, in runtime: SessionRuntime) {
        guard runtime.process != nil else { return }
        noteRemoteTarget(
            host.target(homeDirectory: FileManager.default.homeDirectoryForCurrentUser.path), of: runtime)
    }

    // MARK: Reconnecting

    /// Called when the `ssh` of a profile's tab ended: forgets the machine, and — when the profile asks
    /// for it and `ssh` reported an error of its own — schedules the next attempt.
    func remoteProcessEnded(_ runtime: SessionRuntime, exitCode: Int32?, uptime: TimeInterval) {
        noteRemoteTarget(nil, of: runtime)
        let policy = reconnectPolicy
        guard let host = remoteHost(of: runtime.id), host.reconnects, policy.shouldReconnect(exitCode: exitCode) else {
            runtime.reconnectAttempts = 0
            return
        }
        let attempt = policy.attemptsCarried(runtime.reconnectAttempts, afterUptime: uptime) + 1
        guard let delay = policy.delay(beforeAttempt: attempt) else {
            // The attempts are used up; the line under the terminal says so and offers to try by hand.
            runtime.reconnectAttempts = 0
            runtime.reconnectGaveUp = true
            return
        }
        runtime.reconnectAttempts = attempt
        runtime.pendingReconnect = PendingReconnect(
            attempt: attempt, maxAttempts: policy.maxAttempts,
            startsAt: dependencies.now().addingTimeInterval(TimeInterval(delay)))
        let id = runtime.id
        let sleep = dependencies.reconnectSleep
        runtime.reconnectTask = Task { [weak self] in
            await sleep(.seconds(delay))
            guard !Task.isCancelled else { return }
            try? await self?.reconnectNow(id)
        }
    }

    /// Starts the attempt that waits now ("Şimdi bağlan"), or the one whose wait is over. Nothing
    /// happens when none waits.
    public func reconnectNow(_ id: SessionID) async throws {
        guard let runtime = sessions[id], runtime.pendingReconnect != nil else { return }
        // The waiting task may be the caller: let go of it first so that it is not cancelled under itself.
        let waiting = runtime.reconnectTask
        runtime.reconnectTask = nil
        runtime.pendingReconnect = nil
        runtime.isReconnecting = true
        defer { runtime.isReconnecting = false }
        try await restart(id, resume: false)
        waiting?.cancel()
    }

    /// Gives up the attempts of a session ("Durdur"); the tab stays ended.
    public func stopReconnecting(_ id: SessionID) {
        guard let runtime = sessions[id] else { return }
        cancelReconnect(runtime)
        runtime.reconnectAttempts = 0
    }

    /// Drops the attempt that waits, if any.
    func cancelReconnect(_ runtime: SessionRuntime) {
        runtime.reconnectTask?.cancel()
        runtime.reconnectTask = nil
        runtime.pendingReconnect = nil
    }

    /// A profile was removed: its tabs stop trying to connect again.
    func remoteHostRemoved(_ id: RemoteHostID) {
        for runtime in sessions.values where runtime.meta.remoteHostID == id {
            cancelReconnect(runtime)
            runtime.reconnectAttempts = 0
            runtime.reconnectGaveUp = false
        }
    }
}
