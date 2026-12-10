import Foundation
import KovanCore

extension SessionStore {
    /// Reads the git branch of the session's directory again, off the main actor (sdd 14.4). The answer
    /// is dropped when the session moved to another directory meanwhile. A new branch also feeds the
    /// purpose classifier.
    func refreshGitBranch(_ runtime: SessionRuntime) {
        let directory = runtime.meta.workingDirectory
        let read = dependencies.gitBranch
        Task { [weak self, weak runtime] in
            let branch = await Task.detached(priority: .utility) { read(directory) }.value
            guard let self, let runtime, sessions[runtime.id] === runtime,
                runtime.meta.workingDirectory == directory, runtime.meta.gitBranch != branch
            else { return }
            applyGitBranch(branch, to: runtime)
        }
    }

    /// Records a branch that was read for the session's current directory.
    func applyGitBranch(_ branch: String?, to runtime: SessionRuntime) {
        runtime.meta.gitBranch = branch
        if let branch, runtime.classifier.ingest(gitBranch: branch) != nil {
            runtime.meta.purpose = runtime.classifier.current
        }
        persist(runtime)
    }
}

extension AgentEvent {
    /// Whether the agent may have switched branches by the time this event arrives: a session starts,
    /// a tool has run, a turn has ended.
    var mayChangeGitBranch: Bool {
        switch self {
        case .sessionStarted, .toolDidRun, .turnCompleted, .turnFailed: true
        default: false
        }
    }
}
