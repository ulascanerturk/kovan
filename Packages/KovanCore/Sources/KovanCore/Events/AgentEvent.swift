import Foundation

/// An agent event normalised by an adapter, the same for every CLI.
public enum AgentEvent: Sendable, Equatable {
    /// The agent session started.
    case sessionStarted(agentSessionID: String?, model: ModelRef?, source: StartSource)
    /// The agent session ended; the shell it ran in may live on.
    case sessionEnded(reason: String?)
    /// The user submitted a prompt. Used by the classifier in memory only; never stored.
    case promptSubmitted(text: String)
    /// A tool is about to run. `call` is the whole call as the adapter read it (the same structure an approval
    /// request carries); in memory only — the event is never coded, and the event log and the diagnostic bundle
    /// take its kind and tool name only. Nil when the adapter could not read the tool input.
    case toolWillRun(name: String, input: ToolInputSummary, call: ToolCall? = nil)
    /// A tool finished. `call` tells this call from another call of the same tool, so that a pending approval is
    /// released only by its own call (design §12.1); in memory only, like ``toolWillRun(name:input:call:)``'s.
    case toolDidRun(name: String, ok: Bool, call: ToolCall? = nil)
    /// A tool call waits for approval.
    case approvalRequested(ApprovalRequest)
    /// The agent waits for the user to reply.
    case awaitingInput(message: String?)
    /// The turn finished successfully.
    case turnCompleted
    /// The turn failed.
    case turnFailed(message: String?)
    /// Context usage changed.
    case contextUpdated(ContextUsage)
    /// The model changed.
    case modelChanged(ModelRef)
    /// The agent raised a notification.
    case notification(title: String?, body: String)
    /// The agent is compacting its context.
    case compacting
    /// The account's usage limits changed (for example the five-hour window of a subscription).
    case accountUsageUpdated(AccountUsage)
}
