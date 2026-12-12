import Foundation

/// How much a working tree differs from its last commit, without the lines themselves (ADR-0024).
public struct WorkingTreeSummary: Sendable, Equatable {
    /// The top directory of the repository.
    public var root: URL
    /// Files that differ, untracked ones included.
    public var files: Int
    /// Lines added in tracked files.
    public var additions: Int
    /// Lines removed in tracked files.
    public var deletions: Int
    /// Untracked files, counted among ``files``; their lines are not counted.
    public var untracked: Int

    /// Creates a summary.
    public init(root: URL, files: Int, additions: Int, deletions: Int, untracked: Int = 0) {
        self.root = root
        self.files = files
        self.additions = additions
        self.deletions = deletions
        self.untracked = untracked
    }

    /// Whether the working tree matches its last commit.
    public var isClean: Bool { files == 0 }
}

/// The open pull request of a branch, as far as the sidebar needs it (ADR-0024).
public struct PullRequestInfo: Sendable, Equatable {
    /// The pull request's number.
    public var number: Int
    /// Its title, shortened.
    public var title: String
    /// Whether it is a draft.
    public var isDraft: Bool

    /// Creates the information.
    public init(number: Int, title: String, isDraft: Bool) {
        self.number = number
        self.title = title
        self.isDraft = isDraft
    }
}
