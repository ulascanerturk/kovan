import KovanCore

extension SessionStore {
    /// Records how the status the session shows came about: from one of the agent's own hooks, or from reading
    /// the terminal. The autopilot types only into a prompt a hook vouches for (see
    /// ``SessionRuntime/statusIsFromHook``).
    ///
    /// Hook-derived: a change of status by a hook event that says the agent is at its prompt (session start, turn
    /// completed, turn failed, waiting for the user), and such an event repeated while the status stays. Not
    /// hook-derived: any change by an inference from activity or by an OSC signal, a process that ended, an
    /// event that only carries data. Looking at a session (`completed` becomes `idle`) changes nothing here.
    func noteStatusSource(of runtime: SessionRuntime, input: SessionInput, from old: SessionStatus) {
        let status = runtime.state.status
        switch input {
        case .agent(let event):
            if status != old {
                runtime.statusIsFromHook = event.evidencesPrompt
            } else if event.evidencesPrompt, status.acceptsTypedCommands {
                runtime.statusIsFromHook = true
            }
        case .inferred, .terminal:
            if status != old { runtime.statusIsFromHook = false }
        case .processExited:
            runtime.statusIsFromHook = false
        case .approvalResolved, .viewed:
            break
        }
        // The agent's turn began (or the session left the prompt): a prompt typed earlier has been taken.
        if status == .running || status == .exited { runtime.typedPromptAwaitsTurn = false }
    }
}
