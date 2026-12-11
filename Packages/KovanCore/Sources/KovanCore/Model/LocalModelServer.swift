import Foundation

/// A model server on this Mac that an account profile points at instead of a cloud account (ADR-0022).
///
/// The agent CLI talks to it; Kovan itself only asks it for its list of models, and only when the
/// address is this Mac's loopback interface.
public struct LocalModelServer: Codable, Sendable, Hashable {
    /// The product that serves the models. The raw values are stored (`account_profile.local_server_json`).
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Ollama, 0.14 or later.
        case ollama
        /// LM Studio, 0.4.1 or later.
        case lmStudio = "lm-studio"
    }

    /// The product that serves the models.
    public var kind: Kind
    /// The root address of the server, without a path: `http://localhost:11434`.
    public var baseURL: URL

    /// Creates a server; without an address it is the product's default one.
    public init(kind: Kind, baseURL: URL? = nil) {
        self.kind = kind
        self.baseURL = baseURL ?? kind.defaultBaseURL
    }

    /// Whether the address is one Kovan may ask for models: see ``isLoopback(_:)``.
    public var isLoopback: Bool { Self.isLoopback(baseURL) }

    /// Whether the server is at its product's default address.
    public var usesDefaultAddress: Bool { baseURL == kind.defaultBaseURL }

    /// Whether an address is a plain root address on this Mac's loopback interface: `http` or `https`,
    /// the host `localhost`, `::1` or `127.x.y.z` in dotted decimal, no user, password, path, query or
    /// fragment.
    ///
    /// The check is deliberately narrow. Other spellings of a loopback address (`2130706433`,
    /// `0x7f.0.0.1`, `localhost.`) are refused rather than interpreted, so that nothing that merely looks
    /// local passes.
    public static func isLoopback(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
            url.path.isEmpty || url.path == "/",
            let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty
        else { return false }
        if host == "localhost" || host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.allSatisfy({ !$0.isEmpty && $0.count <= 3 && UInt8($0) != nil }) else {
            return false
        }
        return parts[0] == "127"
    }

    /// An address the user typed, as a server address; nil when it is not a loopback root address. A bare
    /// `localhost:11434` gets the `http` scheme and a trailing slash is dropped.
    public static func address(from text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") { trimmed = "http://" + trimmed }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), isLoopback(url) else { return nil }
        return url
    }
}

extension LocalModelServer.Kind {
    /// The address the product listens on unless the user changed it.
    public var defaultBaseURL: URL {
        switch self {
        case .ollama: URL(string: "http://localhost:11434")!  // swiftlint:disable:this force_unwrapping
        case .lmStudio: URL(string: "http://localhost:1234")!  // swiftlint:disable:this force_unwrapping
        }
    }

    /// The token the product's own guide puts in `ANTHROPIC_AUTH_TOKEN`. The server ignores it; it is not
    /// a secret and never goes to the Keychain.
    public var placeholderToken: String {
        switch self {
        case .ollama: "ollama"
        case .lmStudio: "lmstudio"
        }
    }

    /// The name Codex knows the product by (`codex --oss --local-provider <name>`).
    public var codexProviderName: String { placeholderToken }

    /// The product's name.
    public var productName: String {
        switch self {
        case .ollama: "Ollama"
        case .lmStudio: "LM Studio"
        }
    }

    /// The first version that serves the Anthropic Messages API the agent CLIs need.
    public var minimumVersion: String {
        switch self {
        case .ollama: "0.14"
        case .lmStudio: "0.4.1"
        }
    }

    /// The context length, in thousands of tokens, the product's guide recommends for an agent CLI.
    public var recommendedContextThousands: Int {
        switch self {
        case .ollama: 64
        case .lmStudio: 25
        }
    }
}
