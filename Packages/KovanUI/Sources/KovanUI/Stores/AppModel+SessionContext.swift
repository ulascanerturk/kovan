import Foundation
import KovanCore

/// What a sidebar row shows about its session beside the model (design §15.2, ADR-0024): the size of
/// its working tree's changes, the ports its processes listen on and its branch's open pull request.
/// In memory only.
public struct SessionContext: Equatable, Sendable {
    /// How much the working tree differs from its last commit; nil outside a repository or before the
    /// first read.
    public var diff: WorkingTreeSummary?
    /// The TCP ports the session's processes listen on, ascending.
    public var ports: [UInt16] = []
    /// The open pull request of the branch, while the user shows them.
    public var pullRequest: PullRequestInfo?
    /// The linked worktree the session works in, and whether it is clean and merged (ADR-0031); nil in a
    /// repository's main working tree and outside a repository.
    public var worktree: WorktreeState?

    /// Creates an empty context.
    public init(
        diff: WorkingTreeSummary? = nil, ports: [UInt16] = [], pullRequest: PullRequestInfo? = nil,
        worktree: WorktreeState? = nil
    ) {
        self.diff = diff
        self.ports = ports
        self.pullRequest = pullRequest
        self.worktree = worktree
    }
}

/// Keeping the sidebar's session context current (ADR-0024).
extension AppModel {
    /// How often the ports are looked for and the directories checked.
    static let contextTick: Duration = .seconds(3)
    /// How long the answer about a branch's pull request is kept.
    static let pullRequestLifetime: TimeInterval = 300

    /// Starts the periodic look at the sessions; the app calls it once.
    public func startSessionContext() {
        guard contextLoop == nil else { return }
        contextLoop = Task { [weak self] in
            while !Task.isCancelled {
                self?.tickSessionContext()
                try? await Task.sleep(for: Self.contextTick)
            }
        }
    }

    /// One look at every session: the changes of a session whose directory or branch moved since they were
    /// read, the ports of a session whose shell runs something (only while the app is in front), the pull
    /// request of a branch whose answer is old.
    func tickSessionContext() {
        let isActive = sessions.dependencies.isAppActive()
        forgetClosedWorktreeSessions()
        for runtime in sessions.sessions.values {
            if runtime.contextKey != ContextKey(runtime) { scheduleContextRead(runtime.id, after: .zero) }
            if isActive { scanPorts(of: runtime) }
            refreshWorktreeIfNeeded(runtime, isAppActive: isActive)
            lookUpPullRequest(of: runtime)
        }
    }

    /// The working tree of a session may have changed: its size is read again once it is quiet.
    func sessionContextMayHaveChanged(_ id: SessionID) {
        scheduleContextRead(id, after: contextQuietPeriod)
    }

    /// Reads a session's changes after `delay`; a newer call moves the read back.
    private func scheduleContextRead(_ id: SessionID, after delay: Duration) {
        guard let runtime = sessions.sessions[id], let service = workingTrees else { return }
        runtime.contextTask?.cancel()
        let key = ContextKey(runtime)
        runtime.contextKey = key
        runtime.contextTask = Task { [weak self, weak runtime] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let result = await service.summary(of: key.directory)
            guard !Task.isCancelled, let self, let runtime, self.sessions.sessions[runtime.id] === runtime,
                runtime.contextKey == key
            else { return }
            let diff = try? result.get()
            if runtime.context.diff != diff { runtime.context.diff = diff }
            self.lookUpPullRequest(of: runtime)
        }
    }

    /// Looks for the listening ports of a session whose shell has children; a session without them has none.
    private func scanPorts(of runtime: SessionRuntime) {
        guard let scan = listeningPorts, let process = runtime.process, process.exit == nil,
            process.hasRunningChildren
        else {
            if !runtime.context.ports.isEmpty { runtime.context.ports = [] }
            return
        }
        let pid = process.processID
        Task { [weak runtime] in
            let ports = await Task.detached(priority: .utility) { scan(pid) }.value
            guard let runtime, runtime.process?.processID == pid, runtime.context.ports != ports else { return }
            runtime.context.ports = ports
        }
    }

    /// Asks for the open pull request of a session's branch, while the user shows them: one question per
    /// repository and branch, answered for ``pullRequestLifetime``.
    func lookUpPullRequest(of runtime: SessionRuntime) {
        guard showsPullRequests, let lookup = pullRequests, let root = runtime.context.diff?.root,
            let branch = runtime.meta.gitBranch
        else {
            if runtime.context.pullRequest != nil { runtime.context.pullRequest = nil }
            return
        }
        let key = "\(root.path)\n\(branch)"
        let now = sessions.dependencies.now()
        if let cached = pullRequestCache[key], now.timeIntervalSince(cached.at) < Self.pullRequestLifetime {
            if runtime.context.pullRequest != cached.info { runtime.context.pullRequest = cached.info }
            return
        }
        guard !pullRequestsAsking.contains(key) else { return }
        pullRequestsAsking.insert(key)
        Task { [weak self] in
            let info = await lookup.openPullRequest(in: root)
            guard let self else { return }
            self.pullRequestsAsking.remove(key)
            self.pullRequestCache[key] = (info, self.sessions.dependencies.now())
            guard self.showsPullRequests else { return }
            for other in self.sessions.sessions.values
            where other.context.diff?.root == root && other.meta.gitBranch == branch {
                if other.context.pullRequest != info { other.context.pullRequest = info }
            }
        }
    }

    /// Turns the pull requests of the sidebar on or off (View menu, palette). Off, nothing is asked and
    /// what was shown goes.
    public func togglePullRequests() {
        showsPullRequests.toggle()
        if showsPullRequests {
            for runtime in sessions.sessions.values { lookUpPullRequest(of: runtime) }
        } else {
            pullRequestCache = [:]
            for runtime in sessions.sessions.values where runtime.context.pullRequest != nil {
                runtime.context.pullRequest = nil
            }
        }
    }
}

/// What a session's changes were read for: its directory and branch.
struct ContextKey: Equatable {
    var directory: URL
    var branch: String?

    @MainActor init(_ runtime: SessionRuntime) {
        directory = runtime.meta.workingDirectory
        branch = runtime.meta.gitBranch
    }
}

/// The words and marks of a session's context in the sidebar (design §15.2).
enum SessionContextPresentation {
    /// The changes in parts: `+a` and `−d` (a side that is zero is left out), or `n dosya` when only
    /// untracked or binary files changed; nil when clean.
    static func diffParts(_ summary: WorkingTreeSummary?) -> (added: String?, removed: String?, files: String?)? {
        guard let summary, !summary.isClean else { return nil }
        if summary.additions == 0 && summary.deletions == 0 {
            return (nil, nil, Strings.format("context.files", summary.files))
        }
        return (
            summary.additions > 0 ? "+\(summary.additions)" : nil,
            summary.deletions > 0 ? "−\(summary.deletions)" : nil,
            nil
        )
    }

    /// The changes as one text: `+14 −4`, `+63`, `1 dosya`; nil when clean.
    static func diffText(_ summary: WorkingTreeSummary?) -> String? {
        guard let parts = diffParts(summary) else { return nil }
        return [parts.added, parts.removed, parts.files].compactMap { $0 }.joined(separator: " ")
    }

    /// The first port, and how many more: `:3000`, `:3000 +2`.
    static func portsText(_ ports: [UInt16]) -> String? {
        guard let first = ports.first else { return nil }
        return ports.count > 1 ? ":\(first) +\(ports.count - 1)" : ":\(first)"
    }

    /// What the row's tooltip says about the context; nil when there is nothing.
    static func help(_ context: SessionContext) -> String? {
        var lines: [String] = []
        if let diff = context.diff, !diff.isClean {
            lines.append(Strings.format("context.help.diff", diff.files, diff.additions, diff.deletions))
            if diff.untracked > 0 { lines.append(Strings.format("context.help.untracked", diff.untracked)) }
        }
        if !context.ports.isEmpty {
            lines.append(Strings.format("context.help.ports", context.ports.map(String.init).joined(separator: ", ")))
        }
        if let pr = context.pullRequest {
            let key = pr.isDraft ? "context.help.prDraft" : "context.help.pr"
            lines.append(Strings.format(key, pr.number, pr.title))
        }
        if context.worktree?.isRemovable == true { lines.append(Strings.text("context.help.worktreeMerged")) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// What VoiceOver reads about the context, in short sentences.
    static func accessibility(_ context: SessionContext) -> [String] {
        var parts: [String] = []
        if let diff = context.diff, !diff.isClean {
            parts.append(Strings.format("context.a11y.diff", diff.files, diff.additions, diff.deletions))
        }
        if !context.ports.isEmpty {
            parts.append(
                Strings.format("context.a11y.ports", context.ports.map(String.init).joined(separator: ", ")))
        }
        if let pr = context.pullRequest { parts.append(Strings.format("context.a11y.pr", pr.number)) }
        if context.worktree?.isRemovable == true { parts.append(Strings.text("context.a11y.worktreeMerged")) }
        return parts
    }
}
