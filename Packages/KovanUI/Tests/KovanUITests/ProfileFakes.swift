import Foundation
import KovanAgents
import KovanCore
import os

@testable import KovanUI

/// `ProfileServicing` over memory: records what the screens ask for and touches no file, Keychain or process.
final class FakeProfileServices: ProfileServicing {
    enum Call: Equatable {
        case createDirectory(URL)
        case previewHooks
        case installHooks(AccountID)
        case uninstallHooks(AccountID)
        case storeSecret(variable: String, account: AccountID)
        case deleteSecrets(AccountID)
        case removeDirectory(AccountID)
        case checkVersion(AccountID)
    }

    struct Failure: LocalizedError {
        var errorDescription: String? { "fake failure" }
    }

    private struct State {
        var calls: [Call] = []
        var secrets: [KeychainRef: String] = [:]
        var failing: Set<String> = []
        var version = CLIVersionResult.version("2.1.0 (Claude Code)")
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// What each preview and each installation was asked about deciding approvals in Kovan.
    let decisionChoices = OSAllocatedUnfairLock(initialState: [Bool]())
    let installedWithDecisions = OSAllocatedUnfairLock(initialState: [Bool]())
    /// The accounts that already exist on this Mac, as discovery would list them.
    let existing = OSAllocatedUnfairLock(initialState: [ExistingClaudeAccount]())
    /// Accounts that are not listed but can be found by their short code.
    let resolvable = OSAllocatedUnfairLock(initialState: [ExistingClaudeAccount]())
    /// When set, a preview with decisions in Kovan reports no change (the profile is installed that way).
    let unchangedWhenDeciding = OSAllocatedUnfairLock(initialState: false)
    let supportedAgents: Set<AgentKind>
    /// What a model server on this Mac answers, and the servers that were asked.
    let localModelResult = OSAllocatedUnfairLock<Result<[CatalogModel], LocalModelListError>>(
        initialState: .failure(.unreachable))
    let localModelRequests = OSAllocatedUnfairLock(initialState: [LocalModelServer]())
    static let base = URL(fileURLWithPath: "/tmp/kovan-tests/profiles")

    init(supportedAgents: Set<AgentKind> = [.claudeCode]) {
        self.supportedAgents = supportedAgents
    }

    var calls: [Call] { state.withLock { $0.calls } }
    var secrets: [KeychainRef: String] { state.withLock { $0.secrets } }

    /// Makes the named operation (`"install"`, `"uninstall"`, `"deleteSecrets"`, `"removeDirectory"`) throw.
    func fail(_ operation: String) {
        state.withLock { _ = $0.failing.insert(operation) }
    }

    func setVersion(_ result: CLIVersionResult) {
        state.withLock { $0.version = result }
    }

    private func record(_ call: Call, failing operation: String? = nil) throws {
        let fails = state.withLock { state -> Bool in
            state.calls.append(call)
            return operation.map(state.failing.contains) ?? false
        }
        if fails { throw Failure() }
    }

    func proposedDirectory(displayName: String, agent: AgentKind) -> URL {
        Self.base.appendingPathComponent(ProfileDirectories.slug(displayName)).appendingPathComponent("claude")
    }

    func createDirectory(_ directory: URL) throws {
        try record(.createDirectory(directory))
    }

    func previewHooks(for profile: AccountProfile, decidesApprovals: Bool) throws -> HookInstallReport {
        try record(.previewHooks)
        decisionChoices.withLock { $0.append(decidesApprovals) }
        if decidesApprovals, unchangedWhenDeciding.withLock({ $0 }) {
            return HookInstallReport(
                configurationFile: (profile.configDirectory ?? Self.base).appendingPathComponent("settings.json"),
                before: "{}", after: "{}", backupFile: nil, events: ["Stop"])
        }
        return HookInstallReport(
            configurationFile: (profile.configDirectory ?? Self.base).appendingPathComponent("settings.json"),
            before: nil, after: "{\n  \"hooks\" : {}\n}\n", backupFile: nil, events: ["Stop"])
    }

    func installHooks(for profile: AccountProfile, decidesApprovals: Bool) throws -> HookInstallReport {
        try record(.installHooks(profile.id), failing: "install")
        installedWithDecisions.withLock { $0.append(decidesApprovals) }
        return try previewHooks(for: profile, decidesApprovals: decidesApprovals)
    }

    func uninstallHooks(from profile: AccountProfile) throws {
        try record(.uninstallHooks(profile.id), failing: "uninstall")
    }

    func existingAccounts(for agent: AgentKind) -> [ExistingClaudeAccount] {
        agent == .claudeCode ? existing.withLock { $0 } : []
    }

    func resolveExistingAccount(_ text: String, agent: AgentKind) -> ExistingClaudeAccount? {
        guard agent == .claudeCode else { return nil }
        return (existing.withLock { $0 } + resolvable.withLock { $0 }).first { $0.shortCode == text }
    }

    func ownsDirectory(of profile: AccountProfile) -> Bool {
        profile.configDirectory?.path.hasPrefix(Self.base.path) ?? false
    }

    func apiKeyVariable(for agent: AgentKind) -> String? {
        agent == .claudeCode ? "ANTHROPIC_API_KEY" : nil
    }

    func storeSecret(_ value: String, variable: String, for account: AccountID) throws -> KeychainRef {
        try record(.storeSecret(variable: variable, account: account))
        let reference = KeychainRef(service: "app.kovan.account", account: account.raw.uuidString)
        state.withLock { $0.secrets[reference] = value }
        return reference
    }

    func deleteSecrets(of profile: AccountProfile) throws {
        try record(.deleteSecrets(profile.id), failing: "deleteSecrets")
        state.withLock { state in
            for reference in profile.secretRefs.values { state.secrets[reference] = nil }
            // The profile being created is not known to the caller's copy yet; drop its entry by account.
            state.secrets = state.secrets.filter { $0.key.account != profile.id.raw.uuidString }
        }
    }

    func removeDirectory(of profile: AccountProfile) throws {
        try record(.removeDirectory(profile.id), failing: "removeDirectory")
    }

    func models(for profile: AccountProfile) -> [ModelRef] {
        guard profile.provider == .anthropic else { return [] }
        return [
            ModelRef(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", provider: .anthropic),
            ModelRef(id: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", provider: .anthropic),
        ]
    }

    func localModels(on server: LocalModelServer) async -> Result<[CatalogModel], LocalModelListError> {
        localModelRequests.withLock { $0.append(server) }
        return localModelResult.withLock { $0 }
    }

    func checkVersion(of profile: AccountProfile) async -> CLIVersionResult {
        state.withLock { state in
            state.calls.append(.checkVersion(profile.id))
            return state.version
        }
    }
}

/// A profile for tests; the badge letter is the name's first letter.
func makeTestProfile(
    _ name: String, letter: String? = nil, agent: AgentKind = .claudeCode, defaultModel: String? = nil
) -> AccountProfile {
    AccountProfile(
        id: AccountID(), displayName: name, badgeLetter: letter ?? String(name.prefix(1)), colorToken: "account.teal",
        provider: agent == .claudeCode ? .anthropic : .openai, agent: agent,
        configDirectory: FakeProfileServices.base.appendingPathComponent(name.lowercased()).appendingPathComponent(
            "claude"),
        defaultModelID: defaultModel)
}
