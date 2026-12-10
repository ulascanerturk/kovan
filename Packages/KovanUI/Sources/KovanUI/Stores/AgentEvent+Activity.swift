import KovanCore

extension AgentEvent {
    /// Whether the event shows an agent at work in the session: its start, a prompt, a tool call or an
    /// approval request. Reports that can trail the agent's end (status line, stop, notification) do not.
    var startsAgentActivity: Bool {
        switch self {
        case .sessionStarted, .promptSubmitted, .toolWillRun, .approvalRequested: true
        default: false
        }
    }
}
