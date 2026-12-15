import Foundation
import KovanCore

extension AppModel {
    /// The directory a new agent starts in by default: the active session's, else the home directory.
    var defaultAgentDirectory: URL {
        sessions.activeSession?.meta.workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
    }

    /// Opens an agent tab. A failure is reported through ``lastError``; the tab stays, exited, as
    /// ``SessionStore/openAgent(profile:model:in:cwd:)`` leaves it.
    /// - Parameter group: the group to open in; the active group when nil, and a new default group
    ///   when there is none.
    @discardableResult
    func launchAgent(
        profile: AccountProfile, model: ModelRef?, in group: GroupID? = nil, cwd: URL? = nil,
        worktree: WorktreePlan? = nil
    ) -> Task<Void, Never> {
        let target = group ?? activeGroup?.id ?? newGroup(named: Strings.text("sidebar.group.default"))
        let directory = cwd ?? defaultAgentDirectory
        return Task {
            do {
                try await sessions.openAgent(
                    profile: profile, model: model, in: target, cwd: directory, worktree: worktree)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }
}

extension AgentKind {
    /// The vendor whose models the agent runs.
    /// Whether accounts that already exist on this Mac can be linked for this agent.
    var linksExistingAccounts: Bool { self == .claudeCode }

    /// Whether the agent can run against a model server on this Mac (ADR-0022).
    var runsLocalModels: Bool { self == .claudeCode || self == .codex }

    var defaultProvider: ProviderKind {
        switch self {
        case .claudeCode: .anthropic
        case .codex: .openai
        case .geminiCLI: .google
        case .generic, .none: .custom
        }
    }

    /// The agent's product name.
    var productName: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex CLI"
        case .geminiCLI: "Gemini CLI"
        case .generic, .none: "CLI"
        }
    }
}

extension AccountProfile {
    /// The short code of a linked account: the name of its configuration directory without the
    /// leading dot (`~/.claude-work` → `claude-work`). Nil for a profile whose directory Kovan made.
    public var linkedShortCode: String? {
        guard let name = configDirectory?.lastPathComponent, name.hasPrefix(".") else { return nil }
        let code = String(name.dropFirst())
        return code.isEmpty ? nil : code
    }
}
