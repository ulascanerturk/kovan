import Foundation
import KovanCore

/// Installs and removes Kovan's entries in a Claude Code `settings.json`.
///
/// Rules (design: "Hook kurulumu"): idempotent, reversible, the user's own hooks and status line are
/// kept, the file is written atomically with a backup, and a file that cannot be parsed is never
/// overwritten. Kovan's entries are recognised by ``signature`` in their command.
struct ClaudeHookInstaller {
    /// Appears in every command Kovan writes; nothing else is ever removed.
    static let signature = "KOVAN_HOOK"
    /// Seconds an informational hook may run before the CLI gives up on it.
    static let informationalTimeout = 5

    let directory: URL

    private var settingsFile: URL { directory.appendingPathComponent("settings.json") }
    private var backupFile: URL { directory.appendingPathComponent("settings.json.kovan-backup") }
    /// Kovan's own note of what it replaced, so removal can restore it.
    private var stateFile: URL { directory.appendingPathComponent(".kovan-hooks.json") }

    func install(_ options: HookInstallOptions) throws -> HookInstallReport {
        let (before, original) = try read()
        var settings = original
        var hooks = removingKovanEntries(from: settings["hooks"] as? [String: Any] ?? [:])
        for event in ClaudeCodeAdapter.hookEvents {
            var groups = hooks[event] as? [[String: Any]] ?? []
            groups.append(group(for: event, options))
            hooks[event] = groups
        }
        settings["hooks"] = hooks

        let previous = previousStatusLine(in: original)
        settings["statusLine"] = [
            "type": "command", "command": statusLineCommand(chaining: previous?["command"] as? String),
        ]

        // Whenever the file's status line is the user's (or absent) it is what must come back on
        // removal: remember it afresh. Only Kovan's own line leaves the remembered one as it is.
        let remembers = !isKovanStatusLine(original["statusLine"])
        return try write(settings, before: before, options: options) {
            guard remembers else { return }
            let state: [String: Any] = previous.map { ["previousStatusLine": $0] } ?? [:]
            try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]).write(
                to: stateFile, options: .atomic)
        }
    }

    func uninstall(_ options: HookInstallOptions) throws -> HookInstallReport {
        let (before, original) = try read()
        // Never create the file just to remove nothing from it.
        guard before != nil else {
            return HookInstallReport(
                configurationFile: settingsFile, before: nil, after: "", backupFile: nil,
                events: ClaudeCodeAdapter.hookEvents)
        }
        var settings = original
        let hooks = removingKovanEntries(from: settings["hooks"] as? [String: Any] ?? [:])
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        if isKovanStatusLine(settings["statusLine"]) {
            let state = (try? JSONSerialization.jsonObject(with: Data(contentsOf: stateFile))) as? [String: Any]
            settings["statusLine"] = state?["previousStatusLine"]
        }
        return try write(settings, before: before, options: options) {
            try? FileManager.default.removeItem(at: stateFile)
        }
    }

    // MARK: Entries

    private func group(for event: String, _ options: HookInstallOptions) -> [String: Any] {
        var command = "\"${\(Self.signature):-true}\" claude \(event)"
        var timeout = Self.informationalTimeout
        if event == "PermissionRequest", let wait = options.decisionTimeoutMilliseconds, wait > 0 {
            command += " --decision-timeout \(wait)"
            timeout = wait / 1000 + Self.informationalTimeout
        }
        var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": timeout]]]
        if ["PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest"].contains(event) {
            group["matcher"] = "*"
        }
        return group
    }

    /// Outside Kovan `KOVAN_HOOK` is unset and the user's own command runs alone.
    private func statusLineCommand(chaining previous: String?) -> String {
        let fallback = previous ?? "true"
        let chain = previous.map { " --chain \(Self.shellQuoted($0))" } ?? ""
        let hook = "\"$\(Self.signature)\" claude StatusLine\(chain)"
        return "if [ -x \"${\(Self.signature):-}\" ]; then \(hook); else \(fallback); fi"
    }

    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The user's status line to chain: the current one unless it is Kovan's, then the remembered one.
    private func previousStatusLine(in settings: [String: Any]) -> [String: Any]? {
        if isKovanStatusLine(settings["statusLine"]) {
            let state = (try? JSONSerialization.jsonObject(with: Data(contentsOf: stateFile))) as? [String: Any]
            return state?["previousStatusLine"] as? [String: Any]
        }
        return settings["statusLine"] as? [String: Any]
    }

    private func isKovanStatusLine(_ value: Any?) -> Bool {
        ((value as? [String: Any])?["command"] as? String)?.contains(Self.signature) == true
    }

    /// Drops Kovan's handlers; groups and events left empty by that are dropped too.
    private func removingKovanEntries(from hooks: [String: Any]) -> [String: Any] {
        HookConfigurationSupport.removingKovanEntries(from: hooks, signature: Self.signature)
    }

    // MARK: File

    private func read() throws -> (text: String?, settings: [String: Any]) {
        guard let data = FileManager.default.contents(atPath: settingsFile.path) else { return (nil, [:]) }
        let text = String(bytes: data, encoding: .utf8)
        if data.isEmpty || text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true { return (text, [:]) }
        guard let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AgentAdapterError.unreadableConfiguration(path: settingsFile.path)
        }
        return (text, settings)
    }

    private func write(
        _ settings: [String: Any], before: String?, options: HookInstallOptions, afterWrite: () throws -> Void
    ) throws -> HookInstallReport {
        let data = try JSONSerialization.data(
            withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let after = (String(bytes: data, encoding: .utf8) ?? "") + "\n"
        var report = HookInstallReport(
            configurationFile: settingsFile, before: before, after: after, backupFile: nil,
            events: ClaudeCodeAdapter.hookEvents)
        guard !options.dryRun, report.isChange else { return report }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let before {
            report.backupFile = try HookConfigurationSupport.backUpUserFile(
                settingsFile, to: backupFile, text: before, signature: Self.signature)
        }
        try Data(after.utf8).write(to: settingsFile, options: .atomic)
        try afterWrite()
        return report
    }
}
