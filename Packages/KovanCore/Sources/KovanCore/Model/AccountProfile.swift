import Foundation

/// A named set of credentials and configuration an agent CLI runs under.
///
/// Holds Keychain references only (``KeychainRef``), never a secret value.
public struct AccountProfile: Identifiable, Codable, Sendable, Hashable {
    /// Stable identity; also the Keychain account name.
    public let id: AccountID
    /// Display name, for example "Şirket".
    public var displayName: String
    /// The badge letter. A `Character` is not `Codable`, so this is a `String` that holds exactly one
    /// grapheme cluster (for example "Ş").
    public var badgeLetter: String
    /// Theme colour token, for example `account.teal`.
    public var colorToken: String
    /// The vendor of the profile.
    public var provider: ProviderKind
    /// The CLI the profile is for.
    public var agent: AgentKind
    /// Plan description, for example "Claude Team" or "API anahtarı".
    public var planLabel: String?
    /// Directory the CLI reads its configuration from.
    public var configDirectory: URL?
    /// Additional non-secret environment variables.
    public var environment: [String: String]
    /// Keychain references by environment variable name.
    public var secretRefs: [String: KeychainRef]
    /// Model used when a session does not choose one.
    public var defaultModelID: String?
    /// Position in the profile list (`account_profile.sort_index`).
    public var sortIndex: Int
    /// The model server on this Mac the profile runs against instead of a cloud account (ADR-0022);
    /// nil for a cloud profile. A profile with one has the provider ``ProviderKind/local``.
    public var localServer: LocalModelServer?

    /// Creates a profile. `badgeLetter` is reduced to its first grapheme cluster.
    public init(
        id: AccountID,
        displayName: String,
        badgeLetter: String,
        colorToken: String,
        provider: ProviderKind,
        agent: AgentKind,
        planLabel: String? = nil,
        configDirectory: URL? = nil,
        environment: [String: String] = [:],
        secretRefs: [String: KeychainRef] = [:],
        defaultModelID: String? = nil,
        sortIndex: Int = 0,
        localServer: LocalModelServer? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.badgeLetter = badgeLetter.first.map(String.init) ?? ""
        self.colorToken = colorToken
        self.provider = provider
        self.agent = agent
        self.planLabel = planLabel
        self.configDirectory = configDirectory
        self.environment = environment
        self.secretRefs = secretRefs
        self.defaultModelID = defaultModelID
        self.sortIndex = sortIndex
        self.localServer = localServer
    }

    /// Whether the profile runs against a model server on this Mac.
    public var isLocal: Bool { localServer != nil }
}
