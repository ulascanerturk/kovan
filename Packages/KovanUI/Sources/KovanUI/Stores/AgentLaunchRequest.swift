import Foundation
import KovanCore

/// What the launcher needs to start an agent CLI for a session.
public struct AgentLaunchRequest: Sendable, Equatable {
    /// The session the process belongs to; hook events carry this identifier.
    public var sessionID: SessionID
    /// The account profile to run under.
    public var profile: AccountProfile
    /// The model to start with, or nil for the CLI's default.
    public var model: ModelRef?
    /// The CLI's own session to resume, when known.
    public var resume: String?
    /// Where the agent works.
    public var workingDirectory: URL
    /// The worktree to create first (ADR-0031): its commands run in the session's terminal before the
    /// agent, starting from the repository, because ``workingDirectory`` does not exist yet. Nil for a
    /// session that starts where it works.
    public var worktree: WorktreePlan?

    /// Creates a request.
    public init(
        sessionID: SessionID, profile: AccountProfile, model: ModelRef?, resume: String?, workingDirectory: URL,
        worktree: WorktreePlan? = nil
    ) {
        self.sessionID = sessionID
        self.profile = profile
        self.model = model
        self.resume = resume
        self.workingDirectory = workingDirectory
        self.worktree = worktree
    }
}
