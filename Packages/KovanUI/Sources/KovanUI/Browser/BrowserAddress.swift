import Foundation

/// Where a link that was clicked in a terminal goes (ADR-0028).
enum LinkDestination: Equatable {
    /// A web page: the session's browser pane shows it.
    case browserPane(URL)
    /// A scheme that is not opened.
    case ignored
}

/// The addresses the browser pane opens (ADR-0028): `http` and `https`, nothing else. Since 2026-12-15
/// that is any site, not only this Mac; what is still told apart is whether an address is this Mac's —
/// an agent's `kovan browser` works on those pages only (ADR-0029), and only they may have a certificate
/// nobody signed.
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

    /// Whether a URL is a web page: `http` or `https` with a host.
    static func isWebPage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = url.host, !host.isEmpty
        else { return false }
        return true
    }

    /// What the user typed into the address field: a port (`3000`), an address of this Mac without a
    /// scheme (`localhost:5173/x`, loaded over `http`), a site (`example.com/docs`, loaded over `https`) or
    /// a whole `http(s)` URL. Nil when it is no web address: a word, a sentence, another scheme.
    static func parse(_ text: String) -> URL? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        if typed.allSatisfy(\.isASCIIDigit) {
            guard let port = UInt16(typed), port > 0 else { return nil }
            return url(forPort: port)
        }
        if typed.contains("://") {
            guard let url = URL(string: typed), isWebPage(url) else { return nil }
            return normalized(url)
        }
        if let local = URL(string: "http://" + typed), isLoopback(local) { return normalized(local) }
        guard let site = URL(string: "https://" + typed), isWebPage(site), let host = site.host, isSiteName(host)
        else { return nil }
        return site
    }

    /// What `kovan browser open` takes (ADR-0029): a port or an address of this Mac, nothing else.
    static func parseLoopback(_ text: String) -> URL? {
        guard let url = parse(text), isLoopback(url) else { return nil }
        return url
    }

    /// Whether a host typed without a scheme reads as a site: dotted, as `example.com` or an address is.
    /// A single word is more likely a slip than a machine's name.
    private static func isSiteName(_ host: String) -> Bool {
        host.contains(".") && !host.hasPrefix(".") && !host.hasSuffix(".")
    }

    /// Where a link clicked in a terminal goes: the browser pane for a web page, nowhere for any other
    /// scheme.
    static func destination(for url: URL) -> LinkDestination {
        isWebPage(url) ? .browserPane(normalized(url)) : .ignored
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
        /// It is cancelled: a scheme the pane does not open.
        case cancel
    }

    /// The schemes a frame inside the page may load.
    private static let subframeSchemes: Set<String> = ["http", "https", "about", "blob", "data"]

    /// Decides a navigation.
    /// - Parameters:
    ///   - url: where it goes.
    ///   - isMainFrame: whether the whole page would change; a request for a new window counts as one.
    static func decide(url: URL?, isMainFrame: Bool) -> Decision {
        guard let url, let scheme = url.scheme?.lowercased() else { return .cancel }
        guard isMainFrame else { return subframeSchemes.contains(scheme) ? .allow : .cancel }
        if scheme == "about" { return url.absoluteString == "about:blank" ? .allow : .cancel }
        return BrowserAddress.isWebPage(url) ? .allow : .cancel
    }
}

extension Character {
    /// Whether the character is one of `0`…`9`.
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}
