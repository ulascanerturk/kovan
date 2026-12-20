import KovanCore

extension AgentEvent {
    /// Whether the event says the agent is at its prompt, waiting for the user: its session started, its turn
    /// ended (well or badly) or it asks for the user's reply. What the autopilot may type into is known by these,
    /// and by nothing the terminal merely looks like.
    var evidencesPrompt: Bool {
        switch self {
        case .sessionStarted, .turnCompleted, .turnFailed, .awaitingInput: true
        default: false
        }
    }
}
