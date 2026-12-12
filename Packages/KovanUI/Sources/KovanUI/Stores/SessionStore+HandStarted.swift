import Foundation
import KovanCore

/// A shell tab in which the user started an agent CLI by hand, and its way back to a plain shell tab.
extension SessionStore {
    /// Turns a shell tab that hosted a hand-started agent back into a plain shell tab.
    func detachHandStartedAgent(_ runtime: SessionRuntime) {
        Self.detachAgent(from: &runtime.meta)
        runtime.classifier = PurposeClassifier(
            agent: .none, purpose: runtime.meta.purpose, source: runtime.meta.purposeSource)
        runtime.pendingModelSwitch = nil
        dropPendingPrompt(runtime)
        stopWatchingAgentActivity(runtime)
    }

    /// Turns the record of a shell tab that hosted a hand-started agent back into a plain shell tab.
    /// A purpose the user chose is kept.
    static func detachAgent(from meta: inout SessionMeta) {
        meta.agent = .none
        meta.modelID = nil
        meta.modelDisplayName = nil
        meta.agentSessionID = nil
        meta.context = nil
        if meta.purposeSource == .automatic { meta.purpose = .shell }
    }
}
