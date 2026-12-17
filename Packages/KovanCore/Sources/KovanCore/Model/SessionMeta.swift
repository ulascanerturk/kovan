import Foundation

/// Token and cost usage of a session's context window.
public struct ContextUsage: Codable, Sendable, Hashable {
    /// Tokens currently in the context.
    public var usedTokens: Int?
    /// Size of the context window in tokens.
    public var windowTokens: Int?
    /// Used share of the window, 0...100.
    public var usedPercent: Double?
    /// Accumulated cost in US dollars.
    public var costUSD: Double?

    /// Creates a usage snapshot.
    public init(usedTokens: Int? = nil, windowTokens: Int? = nil, usedPercent: Double? = nil, costUSD: Double? = nil) {
        self.usedTokens = usedTokens
        self.windowTokens = windowTokens
        self.usedPercent = usedPercent
        self.costUSD = costUSD
    }
}

/// Everything persisted about one terminal session (tab).
public struct SessionMeta: Identifiable, Codable, Sendable, Hashable {
    /// Stable identity.
    public let id: SessionID
    /// The group the session lives in.
    public var groupID: GroupID
    /// Tab title, for example "Checkout refactor".
    public var title: String
    /// Whether the user set the title, which stops automatic renaming.
    public var titleIsUserSet: Bool
    /// Current working directory.
    public var workingDirectory: URL
    /// Current git branch, if the directory is a repository.
    public var gitBranch: String?
    /// The command the session was launched with, for example `["claude", "--model", "opus"]`.
    public var launchCommand: [String]?
    /// The agent CLI in the session.
    public var agent: AgentKind
    /// The account profile in use.
    public var accountID: AccountID?
    /// Model identifier, for example `claude-opus-5-5`.
    public var modelID: String?
    /// Model display name, for example "Claude Opus 5.5".
    public var modelDisplayName: String?
    /// The CLI's own session identifier, used to resume.
    public var agentSessionID: String?
    /// The remote machine profile the tab was opened with; its process is then `ssh` (ADR-0035).
    public var remoteHostID: RemoteHostID?
    /// What the session is for.
    public var purpose: Purpose
    /// Whether the purpose is automatic or manual.
    public var purposeSource: PurposeSource
    /// Last known status. Not trustworthy after a restart; see ``SessionState/restored(hasUnreadCompletion:)``.
    public var status: SessionStatus
    /// Whether a turn completed while the session was not visible.
    public var hasUnreadCompletion: Bool
    /// Context usage, when the agent reports it.
    public var context: ContextUsage?
    /// Position in its group.
    public var sortIndex: Int
    /// Creation time.
    public var createdAt: Date
    /// Time of the last activity.
    public var lastActivityAt: Date

    /// Creates session metadata; optional values default to "unknown".
    public init(
        id: SessionID,
        groupID: GroupID,
        title: String,
        titleIsUserSet: Bool = false,
        workingDirectory: URL,
        gitBranch: String? = nil,
        launchCommand: [String]? = nil,
        agent: AgentKind = .none,
        accountID: AccountID? = nil,
        modelID: String? = nil,
        modelDisplayName: String? = nil,
        agentSessionID: String? = nil,
        remoteHostID: RemoteHostID? = nil,
        purpose: Purpose = .shell,
        purposeSource: PurposeSource = .automatic,
        status: SessionStatus = .starting,
        hasUnreadCompletion: Bool = false,
        context: ContextUsage? = nil,
        sortIndex: Int = 0,
        createdAt: Date,
        lastActivityAt: Date
    ) {
        self.id = id
        self.groupID = groupID
        self.title = title
        self.titleIsUserSet = titleIsUserSet
        self.workingDirectory = workingDirectory
        self.gitBranch = gitBranch
        self.launchCommand = launchCommand
        self.agent = agent
        self.accountID = accountID
        self.modelID = modelID
        self.modelDisplayName = modelDisplayName
        self.agentSessionID = agentSessionID
        self.remoteHostID = remoteHostID
        self.purpose = purpose
        self.purposeSource = purposeSource
        self.status = status
        self.hasUnreadCompletion = hasUnreadCompletion
        self.context = context
        self.sortIndex = sortIndex
        self.createdAt = createdAt
        self.lastActivityAt = lastActivityAt
    }
}
