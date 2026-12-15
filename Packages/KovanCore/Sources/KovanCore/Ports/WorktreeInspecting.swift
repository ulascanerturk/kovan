import Foundation

/// Where a directory sits in a Git repository's working trees.
public struct WorktreeRepository: Sendable, Equatable {
    /// The root of the working tree that contains the directory.
    public var root: URL
    /// The root of the repository's main working tree (for a bare repository, the repository itself).
    public var mainRoot: URL
    /// The branch checked out in ``root``; nil when its `HEAD` is detached.
    public var branch: String?

    /// Whether ``root`` is a linked worktree, not the main one.
    public var isLinked: Bool { root.standardizedFileURL.path != mainRoot.standardizedFileURL.path }

    /// Creates a description.
    public init(root: URL, mainRoot: URL, branch: String?) {
        self.root = root
        self.mainRoot = mainRoot
        self.branch = branch
    }

    /// Two descriptions are the same when they name the same directories: file URLs of one path can
    /// differ (a trailing slash, how they were made), and a path Git printed must match one Kovan derived.
    public static func == (left: WorktreeRepository, right: WorktreeRepository) -> Bool {
        left.branch == right.branch && left.root.standardizedFileURL.path == right.root.standardizedFileURL.path
            && left.mainRoot.standardizedFileURL.path == right.mainRoot.standardizedFileURL.path
    }
}

/// What Kovan says about a linked worktree (ADR-0031): whether it could be removed without losing work.
public struct WorktreeState: Sendable, Equatable {
    /// Where the worktree is.
    public var repository: WorktreeRepository
    /// No changes and no untracked files: Git would agree to remove it.
    public var isClean: Bool
    /// The branch moved since it was created and all of it is in the main working tree's branch.
    public var isMerged: Bool

    /// Whether removing the worktree is worth suggesting.
    public var isRemovable: Bool { repository.isLinked && isClean && isMerged }

    /// Creates a state.
    public init(repository: WorktreeRepository, isClean: Bool, isMerged: Bool) {
        self.repository = repository
        self.isClean = isClean
        self.isMerged = isMerged
    }
}

/// Why a repository's worktrees could not be read.
public enum WorktreeError: Error, Equatable, Sendable {
    /// No `git` was found on this Mac.
    case gitNotFound
    /// The directory is not inside a Git repository.
    case notARepository
    /// Git did not answer in time.
    case timedOut
    /// Git failed; the text is its message, shortened.
    case failed(String)
}

/// Reads what Kovan needs to know to offer and to clean up worktrees (ADR-0031).
///
/// Read-only, like every `git` run Kovan makes itself (ADR-0023): creating and removing a worktree are
/// commands in the session's terminal (``WorktreePlan``, ``WorktreeRemoval``), never calls of this port.
public protocol WorktreeInspecting: Sendable {
    /// The working tree a directory is in, and the repository's main one.
    func repository(of directory: URL) async -> Result<WorktreeRepository, WorktreeError>

    /// Whether the repository has a local branch of that name.
    func branchExists(_ name: String, in repository: URL) async -> Bool

    /// The text of a project script as committed at a revision (`HEAD`, a branch); nil when there is none,
    /// when it is larger than ``WorktreeScript/maximumBytes`` or not text.
    func script(_ script: WorktreeScript, at revision: String, in repository: URL) async -> String?

    /// The text of a project script as it is in a working tree now; nil as above.
    func script(_ script: WorktreeScript, inWorktree root: URL) async -> String?

    /// Whether the working tree of a directory is clean and its branch merged.
    func state(of directory: URL) async -> Result<WorktreeState, WorktreeError>
}
