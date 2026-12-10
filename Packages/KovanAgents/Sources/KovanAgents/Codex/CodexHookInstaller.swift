import Foundation
import KovanCore

/// Installs and removes Kovan's entries in a Codex `hooks.json`.
///
/// Same rules as the Claude installer: idempotent, reversible, the user's own hooks and unknown
/// top-level keys are kept, the file is written atomically with one backup, and a file that cannot be
/// parsed is never overwritten. Kovan's entries are recognised by ``signature`` in their command.
/// `config.toml` is never read or written. Codex asks the user to trust the new hooks on first run;
/// nothing here bypasses that.
struct CodexHookInstaller {
    /// Appears in every command Kovan writes; nothing else is ever removed.
    static let signature = "KOVAN_HOOK"
    /// Seconds an informational hook may run.
    static let informationalTimeout = 5
    /// `SessionEnd` defaults to 1 second and allows at most 3 (documentation, summarised).
    static let sessionEndTimeout = 2

    let directory: URL

    private var hooksFile: URL { directory.appendingPathComponent("hooks.json") }
    private var backupFile: URL { directory.appendingPathComponent("hooks.json.kovan-backup") }

    func install(_ options: HookInstallOptions) throws -> HookInstallReport {
        let (before, original) = try read()
        var file = original
        var hooks = removingKovanEntries(from: file["hooks"] as? [String: Any] ?? [:])
        for event in CodexAdapter.hookEvents {
            var groups = hooks[event] as? [[String: Any]] ?? []
            groups.append(group(for: event, options))
            hooks[event] = groups
        }
        file["hooks"] = hooks
        return try write(file, before: before, options: options)
    }

    func uninstall(_ options: HookInstallOptions) throws -> HookInstallReport {
        let (before, original) = try read()
        var file = original
        let hooks = removingKovanEntries(from: file["hooks"] as? [String: Any] ?? [:])
        file["hooks"] = hooks.isEmpty ? nil : hooks
        // Never create the file just to remove nothing from it.
        guard before != nil else {
            return HookInstallReport(
                configurationFile: hooksFile, before: nil, after: "", backupFile: nil, events: CodexAdapter.hookEvents)
        }
        return try write(file, before: before, options: options)
    }

    // MARK: Entries

    private func group(for event: String, _ options: HookInstallOptions) -> [String: Any] {
        var command = "\"${\(Self.signature):-true}\" codex \(event)"
        var timeout = event == "SessionEnd" ? Self.sessionEndTimeout : Self.informationalTimeout
        if event == "PermissionRequest", let wait = options.decisionTimeoutMilliseconds, wait > 0 {
            command += " --decision-timeout \(wait)"
            timeout = wait / 1000 + Self.informationalTimeout
        }
        var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": timeout]]]
        // The matcher is a regular expression over the tool name; `.*` matches every tool.
        if ["PreToolUse", "PostToolUse", "PermissionRequest"].contains(event) {
            group["matcher"] = ".*"
        }
        return group
    }

    private func removingKovanEntries(from hooks: [String: Any]) -> [String: Any] {
        HookConfigurationSupport.removingKovanEntries(from: hooks, signature: Self.signature)
    }

    // MARK: File

    private func read() throws -> (text: String?, file: [String: Any]) {
        guard let data = FileManager.default.contents(atPath: hooksFile.path) else { return (nil, [:]) }
        let text = String(bytes: data, encoding: .utf8)
        if data.isEmpty || text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true { return (text, [:]) }
        guard let file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AgentAdapterError.unreadableConfiguration(path: hooksFile.path)
        }
        return (text, file)
    }

    private func write(_ file: [String: Any], before: String?, options: HookInstallOptions) throws
        -> HookInstallReport
    {
        let data = try JSONSerialization.data(
            withJSONObject: file, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let after = (String(bytes: data, encoding: .utf8) ?? "") + "\n"
        var report = HookInstallReport(
            configurationFile: hooksFile, before: before, after: after, backupFile: nil,
            events: CodexAdapter.hookEvents)
        guard !options.dryRun, report.isChange else { return report }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let before {
            report.backupFile = try HookConfigurationSupport.backUpUserFile(
                hooksFile, to: backupFile, text: before, signature: Self.signature)
        }
        try Data(after.utf8).write(to: hooksFile, options: .atomic)
        return report
    }
}
