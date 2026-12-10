import Foundation
import KovanCore
import os

/// When a session's terminal wrote and when the user typed, recorded from the PTY's threads and read on
/// the main actor. Only timestamps: what was written is never seen here.
final class ActivityMeter: Sendable {
    private let inference = OSAllocatedUnfairLock(initialState: AgentActivityInference())

    /// The terminal wrote something.
    func noteOutput(at date: Date) {
        inference.withLock { $0.noteOutput(at: date) }
    }

    /// The user typed or pasted something.
    func noteInput(at date: Date) {
        inference.withLock { $0.noteInput(at: date) }
    }

    /// The agent event the activity points at, or nil.
    func evaluate(status: SessionStatus, now: Date) -> AgentEvent? {
        inference.withLock { $0.evaluate(status: status, now: now) }
    }
}

extension SessionStore {
    /// How often an agent session's activity is looked at.
    static let activityInterval: Duration = .milliseconds(500)

    /// Starts reading the status of an agent session from its terminal activity (sdd 12.2): hooks may
    /// never arrive. Plain shell tabs are not watched; they have shell integration.
    func watchAgentActivity(_ runtime: SessionRuntime) {
        guard runtime.meta.agent != .none, runtime.process != nil, runtime.activityTask == nil else { return }
        let id = runtime.id
        runtime.activityTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.activityInterval)
                guard let self, sessions[id] != nil else { return }
                evaluateAgentActivity(id)
            }
        }
    }

    /// Stops the activity watch of a session whose process ended, whose agent left, or that closed.
    func stopWatchingAgentActivity(_ runtime: SessionRuntime) {
        runtime.activityTask?.cancel()
        runtime.activityTask = nil
    }

    /// Hands what the activity points at to the state machine as a heuristic: a hook event of the last
    /// 30 s still wins there.
    func evaluateAgentActivity(_ id: SessionID) {
        guard let runtime = sessions[id], runtime.meta.agent != .none, runtime.process != nil,
            let meter = runtime.activityMeter,
            let event = meter.evaluate(status: runtime.status, now: dependencies.now())
        else { return }
        reduce(runtime, .inferred(event))
    }
}
