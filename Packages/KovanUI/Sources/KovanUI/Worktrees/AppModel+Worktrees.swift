import Foundation
import KovanCore

/// Worktrees (ADR-0031): the state of a session's worktree in the sidebar, and removing one.
extension AppModel {
    /// Opens the agent launcher with "open in a worktree" ticked (palette).
    public func openLauncherInWorktree() {
        worktrees.launcherStartsTicked = true
        onOpenLauncher?()
    }

    /// Whether the active session is in a linked worktree, which can be removed.
    public var canRemoveWorktree: Bool {
        sessions.activeSession?.context.worktree?.repository.isLinked ?? false
    }

    // MARK: State

    /// Reads whether a session's directory is in a linked worktree, and whether that is clean and merged.
    /// The main working tree and a directory outside a repository leave nothing.
    func refreshWorktree(of runtime: SessionRuntime) {
        guard let inspector = worktrees.inspector, !worktrees.stateReading.contains(runtime.id) else { return }
        let id = runtime.id
        let directory = runtime.meta.workingDirectory
        worktrees.stateReading.insert(id)
        worktrees.stateRead[id] = (sessions.dependencies.now(), directory)
        Task { [weak self, weak runtime] in
            let state = try? await inspector.state(of: directory).get()
            guard let self else { return }
            self.worktrees.stateReading.remove(id)
            guard let runtime, self.sessions.sessions[id] === runtime, runtime.meta.workingDirectory == directory
            else { return }
            let linked = state.flatMap { $0.repository.isLinked ? $0 : nil }
            if runtime.context.worktree != linked { runtime.context.worktree = linked }
        }
    }

    /// Reads a session's worktree state when its directory moved since the last read, and — while the app
    /// is in front — the state of a linked worktree when it is old: its branch is merged somewhere else,
    /// where this session sees nothing change.
    func refreshWorktreeIfNeeded(_ runtime: SessionRuntime, isAppActive: Bool) {
        guard let last = worktrees.stateRead[runtime.id], last.directory == runtime.meta.workingDirectory else {
            refreshWorktree(of: runtime)
            return
        }
        guard isAppActive, runtime.context.worktree != nil,
            sessions.dependencies.now().timeIntervalSince(last.at) >= worktrees.stateLifetime
        else { return }
        refreshWorktree(of: runtime)
    }

    /// Drops what was kept about sessions that are gone.
    func forgetClosedWorktreeSessions() {
        guard worktrees.stateRead.count > sessions.sessions.count else { return }
        worktrees.stateRead = worktrees.stateRead.filter { sessions.sessions[$0.key] != nil }
    }

    // MARK: Removing

    /// The sessions that work inside a directory.
    func sessions(inside directory: URL) -> [SessionRuntime] {
        let root = directory.standardizedFileURL.path
        return sessions.sessions.values.filter {
            let path = $0.meta.workingDirectory.standardizedFileURL.path
            return path == root || path.hasPrefix(root + "/")
        }
        .sorted { $0.meta.sortIndex < $1.meta.sortIndex }
    }

    /// Removes the worktree a session is in, after the user agreed (ADR-0031): its tabs close, and a
    /// shell tab in the repository runs the project's cleanup script — when the user approved it — and
    /// `git worktree remove`, where the user sees them. Never forced; the branch stays.
    /// - Returns: the shell tab the commands run in; nil when nothing was removed.
    @discardableResult
    public func removeWorktree(of id: SessionID) async -> SessionID? {
        guard let runtime = sessions.sessions[id], let inspector = worktrees.inspector,
            let confirm = worktrees.confirmRemoval,
            let state = try? await inspector.state(of: runtime.meta.workingDirectory).get(),
            state.repository.isLinked
        else { return nil }
        let repository = state.repository
        let closing = sessions(inside: repository.root)
        let script = await inspector.script(.cleanup, inWorktree: repository.root)
        let prompt = WorktreeRemovalPrompt(
            directory: repository.root, mainRoot: repository.mainRoot, branch: repository.branch,
            tabs: closing.map(\.meta.title), isClean: state.isClean, isMerged: state.isMerged, cleanupScript: script,
            isCleanupApproved: script.map {
                worktrees.approvals.isApproved(.cleanup, text: $0, repository: repository.mainRoot)
            } ?? false)
        guard let answer = await confirm(prompt) else { return nil }
        let runsCleanup = answer.runsCleanup && script != nil
        if runsCleanup, let script {
            worktrees.approvals.approve(.cleanup, text: script, repository: repository.mainRoot)
        }
        let removal = WorktreeRemoval(
            mainRoot: repository.mainRoot, directory: repository.root, runsCleanup: runsCleanup)
        do {
            // The shell first: a group must not empty out — and go — before its replacement is there.
            let shell = try await sessions.openShell(in: runtime.meta.groupID, cwd: repository.mainRoot)
            for session in closing { await sessions.close(session.id) }
            sessions.sessions[shell]?.process?.write(Array((ShellLine.joined(removal.commands) + "\n").utf8))
            return shell
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }
}
