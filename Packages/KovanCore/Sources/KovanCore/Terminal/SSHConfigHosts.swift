import Foundation

/// The `Host` names of an ssh configuration file, offered as remote machine profiles (ADR-0035).
///
/// Only names are read: a profile made from one uses the name as its machine, and every setting stays
/// in the user's configuration. The text is untrusted input: its size and the number of names are
/// bounded, and a name `ssh` could read as an option is left out.
public enum SSHConfigHosts {
    /// The most bytes of a configuration file that are read.
    public static let maxBytes = 256 * 1024
    /// The most names that are returned.
    public static let maxHosts = 200

    /// The names of the `Host` lines of a configuration text, in order and without repeats.
    ///
    /// Patterns (`*`, `?`, a leading `!`) are not machines and are skipped; `Match` blocks and
    /// `Include` lines are not followed.
    public static func parse(_ text: String) -> [String] {
        var names: [String] = []
        var seen: Set<String> = []
        for rawLine in text.prefix(maxBytes).split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            // `Host a b`, `Host=a`, `host   a`: the keyword, then spaces or one `=`.
            guard let end = line.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "=" }),
                line[..<end].lowercased() == "host"
            else { continue }
            let rest = line[end...].drop { $0 == " " || $0 == "\t" || $0 == "=" }
            for word in rest.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
                let name = word.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                guard !name.contains("*"), !name.contains("?"), !name.hasPrefix("!"), RemoteHost.isValidHost(name),
                    seen.insert(name).inserted
                else { continue }
                names.append(name)
                if names.count == maxHosts { return names }
            }
        }
        return names
    }
}
