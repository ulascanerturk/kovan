import KovanCore

extension SessionStore {
    /// Keeps what the explorer follows current: the remote shell's user and directory and the files a
    /// finished command may have changed (ADR-0016).
    func noteExplorerSignal(_ signal: TerminalSignal, for runtime: SessionRuntime) {
        switch signal {
        case .workingDirectory:
            // A local prompt again: the remote shell's user and directory are gone.
            forgetRemoteShell(of: runtime)
        case .remoteWorkingDirectory(_, let path):
            // Never the local working directory: the path lives on another machine.
            runtime.remoteDirectory = path
            runtime.remoteReportsDirectory = true
        case .title(let title):
            // A prompt title says who and where the remote shell is; a local one is never used.
            runtime.lastPromptIdentity = RemotePrompt.identity(fromTitle: title)
            if runtime.remoteTarget != nil, let identity = runtime.lastPromptIdentity {
                adopt(identity, in: runtime)
            }
        case .commandFinished:
            runtime.explorer.contentMayHaveChanged()
            onWorkingTreeMayHaveChanged?(runtime.id)
        default:
            break
        }
    }

    /// Records the machine an `ssh` command in the foreground is connected to. The remote user and
    /// directory are forgotten when the connection ends or another one replaces it; what the remote
    /// shell reported just before the command was recognised is kept.
    func noteRemoteTarget(_ target: SSHTarget?, of runtime: SessionRuntime) {
        guard target != runtime.remoteTarget else { return }
        let replaces = runtime.remoteTarget != nil
        if target == nil || replaces { forgetRemoteShell(of: runtime) }
        runtime.remoteTarget = target
        if target != nil, !replaces, let identity = runtime.lastPromptIdentity {
            adopt(identity, in: runtime)
        }
    }

    private func adopt(_ identity: RemotePromptIdentity, in runtime: SessionRuntime) {
        runtime.remoteUser = identity.user
        if !runtime.remoteReportsDirectory { runtime.remoteDirectory = identity.directory }
    }

    private func forgetRemoteShell(of runtime: SessionRuntime) {
        runtime.remoteDirectory = nil
        runtime.remoteUser = nil
        runtime.remoteReportsDirectory = false
    }
}
