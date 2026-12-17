import Foundation
import KovanCore

extension SessionStore {
    /// Leaves the alternate screen, turns mouse reporting and bracketed paste off, shows the cursor,
    /// resets the text attributes and starts a new line.
    static let terminalReset: [UInt8] = Array(
        "\u{1b}[?1049l\u{1b}[?1000l\u{1b}[?1002l\u{1b}[?1003l\u{1b}[?1006l\u{1b}[?2004l\u{1b}[?25h\u{1b}[0m\r\n".utf8)

    /// Whether the session's process has ended, so the tab can be started again in place.
    public func canRestart(_ id: SessionID) -> Bool {
        guard let runtime = sessions[id] else { return false }
        return runtime.process == nil && runtime.status == .exited && !runtime.isStarting
    }

    /// Whether the agent's own conversation can be continued: an agent tab of an account whose CLI
    /// reported a session identifier.
    public func canResume(_ id: SessionID) -> Bool {
        guard let runtime = sessions[id], canRestart(id) else { return false }
        return runtime.meta.agent != .none && runtime.meta.accountID != nil && runtime.meta.agentSessionID != nil
    }

    /// Starts an ended session again in the same tab.
    ///
    /// A shell starts in its last directory (the home directory when that is gone). An agent tab
    /// starts its CLI with the same account and model; with `resume` the CLI continues its own
    /// conversation, otherwise it begins a new one. A remote machine's tab connects again with its
    /// profile as it is now (ADR-0035).
    public func restart(_ id: SessionID, resume: Bool) async throws {
        guard let runtime = sessions[id] else { return }
        guard runtime.process == nil, !runtime.isStarting else { throw SessionError.stillRunning }
        runtime.isStarting = true
        defer { runtime.isStarting = false }
        // A shell tab that still carries a hand-started agent's marks starts as the shell it is.
        if runtime.meta.accountID == nil, runtime.meta.agent != .none { detachHandStartedAgent(runtime) }
        var directory = runtime.meta.workingDirectory
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory) || !isDirectory.boolValue
        {
            directory = FileManager.default.homeDirectoryForCurrentUser
        }

        // The user's own restart starts the reconnect attempts over; an attempt of theirs keeps counting.
        cancelReconnect(runtime)
        runtime.reconnectGaveUp = false
        if !runtime.isReconnecting { runtime.reconnectAttempts = 0 }

        let spec: SpawnSpec
        var connectingTo: RemoteHost?
        if let hostID = runtime.meta.remoteHostID {
            // A remote machine's tab connects again; without its profile there is nothing to run.
            guard let host = remoteHost?(hostID) else { throw SessionError.noRemoteHost }
            spec = dependencies.remoteSpec(id, host)
            connectingTo = host
        } else if runtime.meta.agent == .none || runtime.meta.accountID == nil {
            spec = dependencies.shellSpec(id, directory)
        } else {
            guard let profile = runtime.meta.accountID.flatMap({ accountProfile?($0) }) else {
                throw SessionError.noAccountProfile
            }
            let model = runtime.meta.modelID.map {
                ModelRef(id: $0, displayName: runtime.meta.modelDisplayName ?? $0, provider: profile.provider)
            }
            let agentSession = resume ? runtime.meta.agentSessionID : nil
            let request = AgentLaunchRequest(
                sessionID: id, profile: profile, model: model, resume: agentSession, workingDirectory: directory)
            spec = try await dependencies.agentSpec(request)
            // The tab may have been closed while the launcher worked.
            guard sessions[id] === runtime, runtime.process == nil else {
                if sessions[id] == nil { dependencies.sessionEnded(id) }
                return
            }
            // Only now that the launch can proceed is the old conversation let go.
            if !resume {
                runtime.meta.agentSessionID = nil
                runtime.meta.context = nil
            }
        }

        // Whatever the last process left the terminal in — the alternate screen of a program that
        // died, mouse reporting, a hidden cursor — the new one starts on a normal screen.
        runtime.engine.feed(Self.terminalReset)
        runtime.awaitsRestore = false
        runtime.failureMessage = nil
        runtime.state = SessionState(status: .starting, hasUnreadCompletion: false)
        runtime.meta.status = .starting
        runtime.meta.lastActivityAt = dependencies.now()
        persist(runtime)
        do {
            try await start(runtime, spec)
            if let connectingTo { noteConnecting(to: connectingTo, in: runtime) }
        } catch {
            if sessions[id] === runtime { reduce(runtime, .processExited(exitCode: nil)) }
            throw error
        }
    }
}
