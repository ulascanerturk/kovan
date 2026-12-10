import Foundation

/// Helpers shared by the installers of CLIs whose hooks live in a JSON object of
/// `{"<Event>": [{"matcher": …, "hooks": [{"type": "command", "command": …}]}]}` groups.
enum HookConfigurationSupport {
    /// Drops the handlers whose command contains `signature`; groups and events left empty by that are
    /// dropped too. Everything else, including shapes this code does not understand, is kept as is.
    static func removingKovanEntries(from hooks: [String: Any], signature: String) -> [String: Any] {
        var result: [String: Any] = [:]
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]] else {
                result[event] = value
                continue
            }
            let kept: [[String: Any]] = groups.compactMap { group in
                guard let handlers = group["hooks"] as? [[String: Any]] else { return group }
                let remaining = handlers.filter { ($0["command"] as? String)?.contains(signature) != true }
                guard !remaining.isEmpty else { return nil }
                var copy = group
                copy["hooks"] = remaining
                return copy
            }
            if !kept.isEmpty { result[event] = kept }
        }
        return result
    }

    /// Keeps a copy of the user's own configuration file before Kovan changes it.
    ///
    /// Only a file without any entry of Kovan's is the user's own: a file Kovan already wrote into
    /// (a reinstall, an uninstall) must never replace the backup, or the original would be lost.
    /// - Returns: the backup's location when one was written.
    static func backUpUserFile(_ file: URL, to backup: URL, text: String, signature: String) throws -> URL? {
        guard !text.contains(signature) else { return nil }
        try Data(contentsOf: file).write(to: backup, options: .atomic)
        return backup
    }
}
