import Foundation
import KovanCore

/// Engine-independent parsing of escape-sequence payloads into `TerminalSignal`s.
///
/// Program output is untrusted input: every payload is bounded before it is turned into a signal.
enum SignalParsing {
    /// Longest title, notification text or clipboard payload that is passed on, in characters.
    static let maximumTextLength = 4096

    /// Parses the payload of an OSC 133 (shell integration) sequence, e.g. `A`, `C`, `D;0`.
    static func shellIntegration(payload: [UInt8]) -> TerminalSignal? {
        guard let first = payload.first else { return nil }
        switch first {
        case UInt8(ascii: "A"): return .promptStart
        case UInt8(ascii: "B"): return .commandStart
        case UInt8(ascii: "C"): return .commandExecuted
        case UInt8(ascii: "D"):
            // `D`, `D;<exit code>` or `D;<exit code>;key=value…`
            let fields = payload.split(separator: UInt8(ascii: ";"), omittingEmptySubsequences: false)
            guard fields.count > 1, let text = String(bytes: fields[1], encoding: .utf8) else {
                return .commandFinished(exitCode: nil)
            }
            return .commandFinished(exitCode: Int32(text))
        default: return nil
        }
    }

    /// Parses an OSC 7 working-directory report: a `file://host/path` URL or a plain absolute path.
    ///
    /// A URL naming another machine (a remote shell inside `ssh`) becomes `.remoteWorkingDirectory`:
    /// its path must never be taken for a local one.
    static func workingDirectory(
        _ report: String, isLocalHost: (String) -> Bool = LocalHost.matches
    ) -> TerminalSignal? {
        guard report.count <= maximumTextLength else { return nil }
        if report.hasPrefix("file://") {
            guard let url = URL(string: report), url.isFileURL, !url.path.isEmpty else { return nil }
            let host = url.host(percentEncoded: false) ?? ""
            guard isLocalHost(host) else {
                return .remoteWorkingDirectory(host: host, path: url.path(percentEncoded: false))
            }
            return .workingDirectory(URL(fileURLWithPath: url.path))
        }
        guard report.hasPrefix("/") else { return nil }
        return .workingDirectory(URL(fileURLWithPath: report))
    }

    /// Cuts text coming from the program to the maximum length.
    static func bounded(_ text: String) -> String {
        text.count <= maximumTextLength ? text : String(text.prefix(maximumTextLength))
    }
}

/// The names this Mac goes by in OSC 7 reports.
enum LocalHost {
    /// The host name as `gethostname` reports it (what zsh's `$HOST`, bash's `$HOSTNAME` and fish's
    /// `$hostname` hold), lowercased.
    static let name: String = {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count) == 0 else { return "" }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return (String(bytes: bytes, encoding: .utf8) ?? "").lowercased()
    }()

    /// Whether a host of an OSC 7 URL is this Mac: empty, `localhost`, a loopback address, the host name
    /// or its first label (`mac` for `mac.local`).
    static func matches(_ host: String) -> Bool {
        matches(host, localName: name)
    }

    static func matches(_ host: String, localName: String) -> Bool {
        let host = host.lowercased()
        if host.isEmpty || host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]" {
            return true
        }
        guard !localName.isEmpty else { return false }
        if host == localName { return true }
        let shortHost = host.split(separator: ".").first.map(String.init) ?? host
        let shortLocal = localName.split(separator: ".").first.map(String.init) ?? localName
        return shortHost == shortLocal
    }
}
