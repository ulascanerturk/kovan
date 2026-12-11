import Foundation

/// Why the changes of a working tree could not be read.
public enum WorkingTreeDiffError: Error, Equatable, Sendable {
    /// No `git` was found on this Mac.
    case gitNotFound
    /// The directory is not inside a Git repository.
    case notARepository
    /// Git did not answer in time.
    case timedOut
    /// Git failed; the text is its message, shortened.
    case failed(String)
}

/// Reads what a working tree differs by from its last commit (design §15.10).
///
/// Implemented by `KovanTerminal` with short read-only runs of the user's `git` (ADR-0023); the stores in
/// `KovanUI` depend on this protocol only.
public protocol WorkingTreeDiffing: Sendable {
    /// The changes of the repository that contains `directory`: tracked changes against the last commit
    /// and untracked files. Never writes to the repository.
    func snapshot(of directory: URL) async -> Result<WorkingTreeSnapshot, WorkingTreeDiffError>
}
