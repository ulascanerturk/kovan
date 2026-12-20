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
    /// Whether an agent Kovan starts for this profile gets the `kovan` commands as tools: the
    /// ``KovanToolsServer`` is given to the CLI at launch, nothing is written into its configuration
    /// (ADR-0030). On unless the user turned it off.
    public var offersKovanTools: Bool
    /// The third-party device servers an agent started for this profile gets as well (ADR-0032). Empty
    /// unless the user turned one on.
    public var deviceTools: Set<DeviceTool>
    /// Whether the autopilot may approve a request of this profile's sessions by typing the answer into the
    /// terminal when the hook decision path is not open (ADR-0036 item 8). Off unless the user turned it on.
    public var autopilotKeystrokeApproval: Bool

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
        localServer: LocalModelServer? = nil,
        offersKovanTools: Bool = true,
        deviceTools: Set<DeviceTool> = [],
        autopilotKeystrokeApproval: Bool = false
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
        self.offersKovanTools = offersKovanTools
        self.deviceTools = deviceTools
        self.autopilotKeystrokeApproval = autopilotKeystrokeApproval
    }

    /// Decodes a profile. Written out because a profile encoded before ``offersKovanTools`` and
    /// ``deviceTools`` existed has no such keys and means "on" and "none"; a device tool this version does
    /// not know is left out instead of failing the profile.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(AccountID.self, forKey: .id)
        displayName = try values.decode(String.self, forKey: .displayName)
        badgeLetter = try values.decode(String.self, forKey: .badgeLetter)
        colorToken = try values.decode(String.self, forKey: .colorToken)
        provider = try values.decode(ProviderKind.self, forKey: .provider)
        agent = try values.decode(AgentKind.self, forKey: .agent)
        planLabel = try values.decodeIfPresent(String.self, forKey: .planLabel)
        configDirectory = try values.decodeIfPresent(URL.self, forKey: .configDirectory)
        environment = try values.decode([String: String].self, forKey: .environment)
        secretRefs = try values.decode([String: KeychainRef].self, forKey: .secretRefs)
        defaultModelID = try values.decodeIfPresent(String.self, forKey: .defaultModelID)
        sortIndex = try values.decode(Int.self, forKey: .sortIndex)
        localServer = try values.decodeIfPresent(LocalModelServer.self, forKey: .localServer)
        offersKovanTools = try values.decodeIfPresent(Bool.self, forKey: .offersKovanTools) ?? true
        let tools = try values.decodeIfPresent([String].self, forKey: .deviceTools) ?? []
        deviceTools = Set(tools.compactMap(DeviceTool.init(rawValue:)))
        autopilotKeystrokeApproval = try values.decodeIfPresent(Bool.self, forKey: .autopilotKeystrokeApproval) ?? false
    }

    /// Whether the profile runs against a model server on this Mac.
    public var isLocal: Bool { localServer != nil }
}
