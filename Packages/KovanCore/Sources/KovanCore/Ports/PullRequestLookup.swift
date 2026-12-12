import Foundation

/// Finds the open pull request of the branch checked out in a repository (ADR-0024).
///
/// Implemented by `KovanTerminal` with the user's own `gh`. It reaches GitHub, so the app asks only while
/// the user has turned the feature on.
public protocol PullRequestLookup: Sendable {
    /// The open (or draft) pull request of the current branch of the repository at `directory`; nil when
    /// there is none, when `gh` is missing or signed out, or when it fails.
    func openPullRequest(in directory: URL) async -> PullRequestInfo?
}
