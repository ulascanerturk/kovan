import Foundation
import KovanCore
import Observation

/// The launcher's "open in a worktree" choice (ADR-0031): whether, under which name, and whether the
/// project's setup script runs.
///
/// Reads only: the worktree is created by the commands of the ``WorktreePlan`` this gives, in the new
/// session's terminal.
@MainActor
@Observable
public final class WorktreeChoice {
    /// The repository of the launcher's directory; nil outside one, and the choice is not offered.
    public private(set) var repository: WorktreeRepository?
    /// Whether the agent opens in a new worktree.
    public private(set) var isOn = false
    /// The worktree's name, which is its branch.
    public private(set) var name = ""
    /// Whether a local branch of that name exists: it is checked out instead of created.
    public private(set) var branchExists = false
    /// The project's setup script as it will be checked out; nil when the project has none.
    public private(set) var setupScript: String?
    /// Whether the setup script runs. Starts ticked only for a text the user approved before.
    public var runsSetup = false
    /// Whether the script's text is shown.
    public var showsScript = false
    /// Whether a problem with the name is shown: after the user tried to start.
    public private(set) var showsIssue = false

    @ObservationIgnored private let center: WorktreeCenter
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var details: Task<Void, Never>?

    /// Creates the choice.
    public init(center: WorktreeCenter) {
        self.center = center
    }

    // MARK: Reading

    /// Whether the launcher shows the choice: the directory is in a Git repository.
    public var isOffered: Bool { repository != nil }

    /// What is wrong with the name; nil when it can be used.
    public var nameIssue: WorktreeNaming.Issue? { WorktreeNaming.issue(in: name) }

    /// The problem to show under the name field; nil until the user tried to start, or once it is fixed.
    public var visibleIssue: WorktreeNaming.Issue? { isOn && showsIssue ? nameIssue : nil }

    /// Where the worktree will be; nil without a repository or a usable name.
    public var directory: URL? {
        guard let repository, nameIssue == nil else { return nil }
        return WorktreeNaming.directory(forRepository: repository.mainRoot, name: name)
    }

    /// Whether the launcher may start: the choice is off, or it has a usable name.
    public var canStart: Bool { !isOn || (repository != nil && nameIssue == nil) }

    // MARK: Intents

    /// Looks at the launcher's directory; the choice is offered when it is in a repository. A new
    /// directory keeps the name and the box as they are.
    @discardableResult
    public func load(directory: URL) -> Task<Void, Never> {
        loading?.cancel()
        let inspector = center.inspector
        let task = Task { [weak self] in
            let found = try? await inspector?.repository(of: directory).get()
            guard !Task.isCancelled, let self else { return }
            self.repository = found
            if found == nil { self.isOn = false }
            await self.refreshDetails().value
        }
        loading = task
        return task
    }

    /// Opens the launcher fresh: nothing chosen, unless "open in a worktree" asked for it.
    public func reset() {
        isOn = center.launcherStartsTicked
        center.launcherStartsTicked = false
        name = ""
        branchExists = false
        setupScript = nil
        runsSetup = false
        showsScript = false
        showsIssue = false
    }

    /// Ticks or clears the box.
    public func setOn(_ value: Bool) {
        guard isOffered || !value else { return }
        isOn = value
        showsIssue = false
    }

    /// Takes what the user typed as the name.
    public func setName(_ text: String) {
        guard text != name else { return }
        name = text
        refreshDetails()
    }

    /// The user tried to start with a name that cannot be used: say why.
    public func reportIssue() {
        showsIssue = true
    }

    /// The worktree to create, once what is known about the name is current; nil when the choice is off
    /// or the name unusable. A script the user left ticked is approved by this.
    public func plan() async -> WorktreePlan? {
        await loading?.value
        await details?.value
        guard isOn, let repository, let directory else { return nil }
        let runs = runsSetup && setupScript != nil
        if runs, let setupScript {
            center.approvals.approve(.setup, text: setupScript, repository: repository.mainRoot)
        }
        return WorktreePlan(
            repository: repository.root, name: name, directory: directory, branchExists: branchExists,
            runsSetup: runs)
    }

    // MARK: Private

    /// Reads what depends on the name: whether its branch exists, and the setup script that will be
    /// checked out — the branch's own when it exists, else the one of the commit the user is on.
    @discardableResult
    private func refreshDetails() -> Task<Void, Never> {
        details?.cancel()
        let inspector = center.inspector
        let repository = repository
        let name = name
        let task = Task { [weak self] in
            var exists = false
            var script: String?
            if let inspector, let repository, WorktreeNaming.issue(in: name) == nil {
                exists = await inspector.branchExists(name, in: repository.root)
                script = await inspector.script(
                    .setup, at: exists ? "refs/heads/\(name)" : "HEAD", in: repository.root)
            }
            guard !Task.isCancelled, let self else { return }
            self.branchExists = exists
            guard script != self.setupScript else { return }
            self.setupScript = script
            self.showsScript = false
            // Ticked by itself only for a text the user approved before.
            self.runsSetup =
                script.map { text in
                    repository.map { self.center.approvals.isApproved(.setup, text: text, repository: $0.mainRoot) }
                        ?? false
                } ?? false
        }
        details = task
        return task
    }
}
