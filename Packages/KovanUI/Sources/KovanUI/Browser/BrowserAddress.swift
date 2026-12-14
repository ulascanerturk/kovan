import Foundation

/// Where a link that was clicked in a terminal goes (ADR-0028).
enum LinkDestination: Equatable {
    /// A page of this Mac: the session's browser pane shows it.
    case browserPane(URL)
    /// Another web page: the default browser opens it.
    case external(URL)
    /// A scheme that is not opened.
    case ignored
}

/// The addresses the browser pane opens (ADR-0028): `http` and `https` on this Mac, nothing else.
///
/// The same check runs where an address is typed, where a terminal link is routed and where the web
/// view asks whether it may navigate.
enum BrowserAddress {
    /// Whether a host names this Mac: `localhost`, a name under `.localhost`, `127.0.0.0/8`, `::1`, or one
    /// of the "every interface" addresses servers print (`0.0.0.0`, `::`).
    static func isLoopbackHost(_ host: String) -> Bool {
        var name = host.lowercased()
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        if name.hasSuffix(".") { name.removeLast() }
        if name == "localhost" || name.hasSuffix(".localhost") { return true }
        var v4 = in_addr()
        if inet_pton(AF_INET, name, &v4) == 1 {
            let address = UInt32(bigEndian: v4.s_addr)
            return address >> 24 == 127 || address == 0
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, name, &v6) == 1 {
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            // `::1` is the loopback address, `::` every interface.
            return bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last.map { $0 <= 1 } == true
        }
        return false
    }

    /// Whether a URL is a web page of this Mac.
    static func isLoopback(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = url.host, !host.isEmpty
        else { return false }
        return isLoopbackHost(host)
    }

    /// The address as it is loaded: an "every interface" host becomes `localhost`.
    static func normalized(_ url: URL) -> URL {
        guard let host = url.host, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard name == "0.0.0.0" || name == "::" else { return url }
        components.host = "localhost"
        return components.url ?? url
    }

    /// The page of a port of this Mac.
    static func url(forPort port: UInt16) -> URL {
        URL(string: "http://localhost:\(port)") ?? URL(fileURLWithPath: "/")
    }

    /// What the user typed into the address field: a port (`3000`), an address without a scheme
    /// (`localhost:5173/x`) or a whole URL. Nil when it is not a web page of this Mac.
    static func parse(_ text: String) -> URL? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        if typed.allSatisfy(\.isASCIIDigit) {
            guard let port = UInt16(typed), port > 0 else { return nil }
            return url(forPort: port)
        }
        let candidate = typed.contains("://") ? typed : "http://" + typed
        guard let url = URL(string: candidate), isLoopback(url) else { return nil }
        return normalized(url)
    }

    /// Where a link clicked in a terminal goes: the browser pane for a page of this Mac, the default
    /// browser for another web page, nowhere for any other scheme.
    static func destination(for url: URL) -> LinkDestination {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = url.host, !host.isEmpty
        else { return .ignored }
        return isLoopbackHost(host) ? .browserPane(normalized(url)) : .external(url)
    }

    /// The address as the field shows it: without `http://` and without a lone trailing slash.
    static func display(_ url: URL) -> String {
        var text = url.absoluteString
        if text.hasPrefix("http://") { text.removeFirst("http://".count) }
        if text.hasSuffix("/"), url.path == "/", url.query == nil, url.fragment == nil { text.removeLast() }
        return text
    }

    /// A short name for a place: its host and port (`localhost:3000`, `example.com`).
    static func hostLabel(_ url: URL) -> String {
        guard let host = url.host else { return url.absoluteString }
        return url.port.map { "\(host):\($0)" } ?? host
    }
}

/// Whether the browser pane's web view may follow a navigation (ADR-0028).
enum BrowserNavigationPolicy {
    /// What happens to a navigation.
    enum Decision: Equatable {
        /// The web view loads it.
        case allow
        /// It is cancelled and handed to the default browser: the user clicked a link that leaves this Mac.
        case openExternally(URL)
        /// It is cancelled and the pane says so: the page itself tried to leave this Mac.
        case block(URL)
        /// It is cancelled without a word: a scheme the pane does not open.
        case cancel
    }

    /// The schemes a frame inside the page may load.
    private static let subframeSchemes: Set<String> = ["http", "https", "about", "blob", "data"]

    /// Decides a navigation.
    /// - Parameters:
    ///   - url: where it goes.
    ///   - isMainFrame: whether the whole page would change; a request for a new window counts as one.
    ///   - isUserClick: whether the user clicked a link (not a redirect or a script).
    static func decide(url: URL?, isMainFrame: Bool, isUserClick: Bool) -> Decision {
        guard let url, let scheme = url.scheme?.lowercased() else { return .cancel }
        guard isMainFrame else { return subframeSchemes.contains(scheme) ? .allow : .cancel }
        if scheme == "about" { return url.absoluteString == "about:blank" ? .allow : .cancel }
        guard scheme == "http" || scheme == "https" else { return .cancel }
        if BrowserAddress.isLoopback(url) { return .allow }
        return isUserClick ? .openExternally(url) : .block(url)
    }
}

extension Character {
    /// Whether the character is one of `0`…`9`.
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}
