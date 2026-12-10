import Foundation

/// An agent event normalised by an adapter, the same for every CLI.
public enum AgentEvent: Sendable, Equatable {
    /// The agent session started.
    case sessionStarted(agentSessionID: String?, model: ModelRef?, source: StartSource)
    /// The agent session ended; the shell it ran in may live on.
    case sessionEnded(reason: String?)
    /// The user submitted a prompt. Used by the classifier in memory only; never stored.
    case promptSubmitted(text: String)
    /// A tool is about to run.
    case toolWillRun(name: String, input: ToolInputSummary)
    /// A tool finished.
    case toolDidRun(name: String, ok: Bool)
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
