import Foundation
import KovanAgents
import KovanCore

/// What a model change will do to a session, stated in the palette row and the header menu before it runs
/// (design §14.3: the row says the strategy that will be applied).
public enum ModelSwitchPlan: Sendable, Equatable {
    /// The CLI's own command is typed into the running session now.
    case live
    /// The command is typed when the running turn ends.
    case afterTurn
    /// A new tab starts with the model; the old tab stays (resume with the same CLI session is phase 2).
    case newTab
    /// The CLI cannot change its model in a running session.
    case unavailable
}

/// What a model change did.
public enum ModelSwitchOutcome: Sendable, Equatable {
    /// The command was typed into the session.
    case applied
    /// The command will be typed when the running turn ends.
    case deferred
    /// A new tab was opened with the model.
    case openedTab(SessionID)
}

/// A model change that waits for the session to become idle.
struct PendingModelSwitch {
    var text: String
    var model: ModelRef
}

extension SessionStatus {
    /// Whether the agent is waiting at its prompt, so typed text reaches the prompt and not a running turn.
    /// A failed turn has ended too.
    var acceptsTypedCommands: Bool {
        self == .idle || self == .completed || self == .awaitingInput || self == .failed
    }
}

extension SessionStore {
    /// What `switchModel` would do for this session and model.
    ///
    /// - Parameter inNewTab: whether the change goes to a new tab (`⌥⏎`) or to another account.
    public func modelSwitchPlan(for id: SessionID, to model: ModelRef, inNewTab: Bool = false) -> ModelSwitchPlan {
        guard let runtime = sessions[id], runtime.meta.agent != .none else { return .unavailable }
        if inNewTab { return .newTab }
        switch dependencies.modelSwitchStrategy(runtime.meta.agent, model) {
        case .injectInput:
            guard runtime.process != nil else { return .newTab }
            return canTypeCommand(into: runtime) ? .live : .afterTurn
        case .restartWithResume, .restartFresh: return .newTab
        case .unsupported: return .unavailable
        }
    }

    /// Changes the model of a session by the adapter's strategy (design §14.3).
    ///
    /// Live injection types the CLI's command into the session and shows the new model at once; the
    /// CLI's later `modelChanged` event stays the source of truth and may correct it. A strategy that
    /// restarts opens a new tab with the same account, directory and group; the old tab stays.
    ///
    /// - Parameters:
    ///   - account: the profile to run under, when it is not the session's own; that always opens a new tab.
    ///   - inNewTab: applies the change to a new tab instead of the session (`⌥⏎`).
    /// - Throws: ``SessionError`` when the session is a plain shell, the CLI cannot change its model, or no
    ///   profile is known for the new tab; the launch error of a new tab.
    @discardableResult
    public func switchModel(
        _ id: SessionID, to model: ModelRef, account: AccountProfile? = nil, inNewTab: Bool = false
    ) async throws -> ModelSwitchOutcome {
        guard let runtime = sessions[id] else { return .applied }
        guard runtime.meta.agent != .none else { throw SessionError.noModelOnShell }
        let otherAccount = account.map { $0.id != runtime.meta.accountID } ?? false
        let profile = account ?? runtime.meta.accountID.flatMap { accountProfile?($0) }
        if inNewTab || otherAccount {
            return .openedTab(try await openTab(like: runtime, profile: profile, model: model))
        }
        switch dependencies.modelSwitchStrategy(runtime.meta.agent, model) {
        case .injectInput(let text):
            guard runtime.process != nil else {
                return .openedTab(try await openTab(like: runtime, profile: profile, model: model))
            }
            guard canTypeCommand(into: runtime) else {
                runtime.pendingModelSwitch = PendingModelSwitch(text: text, model: model)
                return .deferred
            }
            inject(PendingModelSwitch(text: text, model: model), into: runtime)
            return .applied
        case .restartWithResume, .restartFresh:
            return .openedTab(try await openTab(like: runtime, profile: profile, model: model))
        case .unsupported:
            throw SessionError.modelSwitchUnsupported
        }
    }

    /// Opens a new agent tab with another account in the session's directory and group; the old tab
    /// stays, because the agent's history lives in the account's own directory (design §14.3).
    /// A plain shell tab works too: the agent tab opens next to it.
    @discardableResult
    public func switchAccount(_ id: SessionID, to profile: AccountProfile) async throws -> SessionID {
        guard let runtime = sessions[id] else { throw SessionError.noAccountProfile }
        return try await openTab(like: runtime, profile: profile, model: nil)
    }

    /// Opens an agent tab in the group and directory of a session.
    private func openTab(like runtime: SessionRuntime, profile: AccountProfile?, model: ModelRef?) async throws
        -> SessionID
    {
        guard let profile else { throw SessionError.noAccountProfile }
        return try await openAgent(
            profile: profile, model: model, in: runtime.meta.groupID, cwd: runtime.meta.workingDirectory)
    }

    /// Types a model command into the session and shows the model at once.
    private func inject(_ change: PendingModelSwitch, into runtime: SessionRuntime) {
        runtime.process?.write(Array(change.text.utf8))
        runtime.meta.modelID = change.model.id
        runtime.meta.modelDisplayName = modelNames?(change.model) ?? change.model.displayName
        runtime.pendingModelSwitch = nil
        persist(runtime)
    }

    /// Types a model change that waited for the turn to end, once the session is back at its prompt.
    func applyPendingModelSwitch(_ runtime: SessionRuntime) {
        guard let pending = runtime.pendingModelSwitch else { return }
        // The agent is gone (its tab is a shell again, or its process ended): nothing to switch.
        guard runtime.meta.agent != .none, runtime.process != nil else {
            runtime.pendingModelSwitch = nil
            return
        }
        guard runtime.status.acceptsTypedCommands else { return }
        inject(pending, into: runtime)
    }

    /// Whether a command typed now reaches the agent's prompt.
    ///
    /// An agent that never reported through a hook (a profile saved without hooks, no helper) stays
    /// "starting" for ever; once its process has been up for a few seconds, waiting for a turn to end
    /// would wait for ever too, so the command is typed.
    func canTypeCommand(into runtime: SessionRuntime) -> Bool {
        if runtime.status.acceptsTypedCommands { return true }
        guard runtime.status == .starting, runtime.state.lastHookEventAt == nil,
            let started = runtime.processStartedAt
        else { return false }
        return dependencies.now().timeIntervalSince(started) >= Self.hooklessGracePeriod
    }

    /// How long a silent agent process is given to report before it counts as running without hooks.
    static var hooklessGracePeriod: TimeInterval { 5 }
}
