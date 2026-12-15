import CryptoKit
import Foundation
import KovanCore

/// The project scripts the user approved (ADR-0031): which text, of which script, of which repository.
///
/// Only a digest is kept — never the script — so approving a script approves exactly that text: an edited
/// one is asked about again.
@MainActor
public final class WorktreeApprovals {
    /// The most approvals kept; the oldest go first.
    static let capacity = 200

    private var keys: [String]
    private let save: ([String]) -> Void

    /// Creates the store.
    /// - Parameters:
    ///   - stored: the approvals kept from earlier launches.
    ///   - save: writes them; the app keeps them in its preferences, tests in memory.
    public init(stored: [String] = [], save: @escaping ([String]) -> Void = { _ in }) {
        keys = stored
        self.save = save
    }

    /// Whether this text of the script was approved for the repository.
    public func isApproved(_ script: WorktreeScript, text: String, repository mainRoot: URL) -> Bool {
        keys.contains(Self.key(script, text: text, repository: mainRoot))
    }

    /// Remembers that the user approved this text of the script for the repository.
    public func approve(_ script: WorktreeScript, text: String, repository mainRoot: URL) {
        let key = Self.key(script, text: text, repository: mainRoot)
        guard !keys.contains(key) else { return }
        keys.append(key)
        if keys.count > Self.capacity { keys.removeFirst(keys.count - Self.capacity) }
        save(keys)
    }

    static func key(_ script: WorktreeScript, text: String, repository mainRoot: URL) -> String {
        let material = [mainRoot.standardizedFileURL.path, script.rawValue, text].joined(separator: "\n")
        return SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// What the user is asked before a worktree is removed (ADR-0031).
public struct WorktreeRemovalPrompt: Sendable, Equatable {
    /// The worktree that would go.
    public var directory: URL
    /// The repository's main working tree, where the command runs.
    public var mainRoot: URL
    /// The worktree's branch; it stays.
    public var branch: String?
    /// The titles of the tabs that close with it.
    public var tabs: [String]
    /// Whether Git would agree to remove it: no changes, no untracked files.
    public var isClean: Bool
    /// Whether its branch is merged.
    public var isMerged: Bool
    /// The project's cleanup script as it is in the worktree, when there is one.
    public var cleanupScript: String?
    /// Whether that text was approved before.
    public var isCleanupApproved: Bool
}

/// The user's answer to a ``WorktreeRemovalPrompt``.
public struct WorktreeRemovalAnswer: Sendable, Equatable {
    /// Whether the cleanup script runs first; saying yes approves its text.
    public var runsCleanup: Bool

    /// Creates an answer.
    public init(runsCleanup: Bool) {
        self.runsCleanup = runsCleanup
    }
}

/// What the worktree features need from outside `KovanUI` (ADR-0031): set by the app.
@MainActor
public final class WorktreeCenter {
    /// Reads repositories; nil offers no worktrees and shows no state.
    public var inspector: (any WorktreeInspecting)?
    /// The scripts the user approved.
    public var approvals = WorktreeApprovals()
    /// Asks the user before a worktree is removed; nil means cancelled. Without it nothing is removed.
    public var confirmRemoval: (@MainActor (WorktreeRemovalPrompt) async -> WorktreeRemovalAnswer?)?
    /// How long the state of a linked worktree is kept before it is read again: a merge happens in
    /// another working tree, where this session sees nothing change.
    public var stateLifetime: TimeInterval = 15

    /// Set by "open in a worktree": the launcher that opens next starts with the box ticked.
    var launcherStartsTicked = false
    /// When each session's worktree state was read, and for which directory.
    var stateRead: [SessionID: (at: Date, directory: URL)] = [:]
    /// The sessions whose state is being read.
    var stateReading: Set<SessionID> = []

    /// Creates an empty center.
    public init() {}
}
