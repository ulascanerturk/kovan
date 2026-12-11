import Foundation
import KovanAgents
import KovanCore

/// The result of running an agent CLI's `--version` for a profile.
public enum CLIVersionResult: Sendable, Equatable {
    /// The CLI answered with this version text.
    case version(String)
    /// The CLI is not on the login shell's `PATH`.
    case notFound
    /// The CLI did not answer in time.
    case timedOut
    /// The command ran but failed; the text is the CLI's or the system's message.
    case failed(String)
}

/// Everything the account screens need from the infrastructure below the UI (ADR-0009).
///
/// `App/` implements it over the adapters, the profile directories and the secret store; the stores
/// and views never name a concrete adapter, the Keychain or a process API. Secret values pass through
/// ``storeSecret(_:variable:for:)`` only and are never returned.
public protocol ProfileServicing: Sendable {
    /// The agents this build can create profiles for; the others are shown as "coming soon".
    var supportedAgents: Set<AgentKind> { get }

    /// The configuration directory for a new profile, not yet created.
    func proposedDirectory(displayName: String, agent: AgentKind) -> URL

    /// Creates a profile's configuration directory, readable only by the user.
    func createDirectory(_ directory: URL) throws

    /// The change installing Kovan's hooks would make, computed without writing anything.
    /// - Parameter decidesApprovals: the approval hook waits for a decision from Kovan's card instead
    ///   of leaving every approval to the CLI's own prompt.
    func previewHooks(for profile: AccountProfile, decidesApprovals: Bool) throws -> HookInstallReport

    /// Installs Kovan's hooks into the profile's CLI configuration. Idempotent.
    @discardableResult
    func installHooks(for profile: AccountProfile, decidesApprovals: Bool) throws -> HookInstallReport

    /// Removes Kovan's hooks from the profile's CLI configuration; does nothing when there is none.
    func uninstallHooks(from profile: AccountProfile) throws

    /// The environment variable an agent reads its API key from, or nil when it has none.
    func apiKeyVariable(for agent: AgentKind) -> String?

    /// Writes a secret to the Keychain and returns the reference the profile keeps.
    func storeSecret(_ value: String, variable: String, for account: AccountID) throws -> KeychainRef

    /// Deletes every Keychain entry the profile refers to.
    func deleteSecrets(of profile: AccountProfile) throws

    /// Deletes the profile's configuration directory. Only directories Kovan created are removed.
    func removeDirectory(of profile: AccountProfile) throws

    /// The accounts of an agent's CLI that already exist on this Mac — set up outside Kovan — and can
    /// be linked instead of creating a new profile. Empty for agents without such accounts.
    func existingAccounts(for agent: AgentKind) -> [ExistingClaudeAccount]

    /// Resolves what the user typed — a short code such as `claude-work`, or a path — to an existing account.
    func resolveExistingAccount(_ text: String, agent: AgentKind) -> ExistingClaudeAccount?

    /// Whether Kovan created the profile's configuration directory. A linked account's directory is
    /// the user's own and is never deleted.
    func ownsDirectory(of profile: AccountProfile) -> Bool

    /// The catalog models of the profile's provider, for selection.
    func models(for profile: AccountProfile) -> [ModelRef]

    /// Runs the CLI's `--version` with the profile's environment through the login shell.
    func checkVersion(of profile: AccountProfile) async -> CLIVersionResult

    /// The models a model server on this Mac lists (ADR-0022). The one request Kovan makes itself: a
    /// `GET` to a loopback address; any other address is refused without a request.
    func localModels(on server: LocalModelServer) async -> Result<[CatalogModel], LocalModelListError>
}
