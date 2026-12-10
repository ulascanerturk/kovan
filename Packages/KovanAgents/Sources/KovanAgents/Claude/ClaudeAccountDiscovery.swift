import Foundation

/// A Claude Code configuration directory that already exists on this Mac — an account the user set up
/// outside Kovan and starts with a short code such as `claude-work`.
public struct ExistingClaudeAccount: Sendable, Equatable, Identifiable {
    /// The directory's name without its leading dot: what the user types to start that account
    /// (`~/.claude-work` → `claude-work`).
    public var shortCode: String
    /// The configuration directory (`CLAUDE_CONFIG_DIR`).
    public var directory: URL
    /// The e-mail address of the signed-in account, when the CLI has recorded one.
    public var emailAddress: String?
    /// The organisation of the signed-in account, when recorded.
    public var organizationName: String?

    /// The directory's path identifies the account.
    public var id: String { directory.path }

    /// Whether the CLI has a signed-in account in this directory.
    public var isSignedIn: Bool { emailAddress != nil }

    /// Creates a description of an existing account.
    public init(shortCode: String, directory: URL, emailAddress: String? = nil, organizationName: String? = nil) {
        self.shortCode = shortCode
        self.directory = directory
        self.emailAddress = emailAddress
        self.organizationName = organizationName
    }

    /// A readable name suggested from the short code: `claude-shifter-emre` → `Shifter Emre`.
    public var suggestedName: String {
        var words = shortCode.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == "." }).map(String.init)
        if words.count > 1, words.first?.lowercased() == "claude" { words.removeFirst() }
        let name = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return name.isEmpty ? "Claude" : name
    }
}

/// Finds the Claude Code accounts that already exist in a home directory and reads who is signed in.
///
/// Only two things are read: directory names, and the `oauthAccount` object of the CLI's `.claude.json`
/// (e-mail address and organisation). Credentials are not in these files and are never looked for.
public enum ClaudeAccountDiscovery {
    /// The CLI's own default directory name.
    public static let defaultDirectoryName = ".claude"

    /// The accounts in `home`: `~/.claude` and every `~/.claude-*` that looks like a configuration
    /// directory, the default first, then by short code.
    public static func accounts(home: URL) -> [ExistingClaudeAccount] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        return
            names
            .filter { $0 == defaultDirectoryName || $0.hasPrefix(defaultDirectoryName + "-") }
            .sorted { ($0 != defaultDirectoryName ? 1 : 0, $0) < ($1 != defaultDirectoryName ? 1 : 0, $1) }
            .compactMap { account(at: home.appendingPathComponent($0, isDirectory: true), home: home) }
    }

    /// Resolves what the user typed to an account: a short code (`claude-work`, or `work` for
    /// `~/.claude-work`), a path with `~`, or an absolute path. Nil when no configuration directory is there.
    public static func resolve(_ text: String, home: URL) -> ExistingClaudeAccount? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var candidates: [URL] = []
        if trimmed.hasPrefix("/") {
            candidates.append(URL(fileURLWithPath: trimmed, isDirectory: true))
        } else if trimmed.hasPrefix("~/") {
            candidates.append(home.appendingPathComponent(String(trimmed.dropFirst(2)), isDirectory: true))
        } else if !trimmed.contains("/") {
            let bare = trimmed.hasPrefix(".") ? String(trimmed.dropFirst()) : trimmed
            candidates.append(home.appendingPathComponent("." + bare, isDirectory: true))
            candidates.append(home.appendingPathComponent(defaultDirectoryName + "-" + bare, isDirectory: true))
        }
        for directory in candidates {
            if let found = account(at: directory, home: home) { return found }
        }
        return nil
    }

    /// The account in a directory, or nil when the directory is not a Claude Code configuration directory.
    public static func account(at directory: URL, home: URL) -> ExistingClaudeAccount? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { return nil }
        let stateFile = stateFile(for: directory, home: home)
        let looksConfigured =
            FileManager.default.fileExists(atPath: stateFile.path)
            || ["settings.json", "projects"].contains {
                FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
            }
        guard looksConfigured else { return nil }
        let name = directory.lastPathComponent
        let identity = identity(in: stateFile)
        return ExistingClaudeAccount(
            shortCode: name.hasPrefix(".") ? String(name.dropFirst()) : name, directory: directory,
            emailAddress: identity.email, organizationName: identity.organization)
    }

    /// Whether a directory is the CLI's own default (`~/.claude`). The CLI keeps that account's state
    /// in `~/.claude.json`, next to the directory, and must not be given `CLAUDE_CONFIG_DIR` for it.
    public static func isDefaultDirectory(_ directory: URL, home: URL) -> Bool {
        directory.standardizedFileURL.path == home.appendingPathComponent(defaultDirectoryName).standardizedFileURL.path
    }

    /// Where the CLI records the signed-in account of a configuration directory.
    static func stateFile(for directory: URL, home: URL) -> URL {
        isDefaultDirectory(directory, home: home)
            ? home.appendingPathComponent(".claude.json")
            : directory.appendingPathComponent(".claude.json")
    }

    /// Reads who is signed in — and nothing else — from the CLI's state file.
    private static func identity(in stateFile: URL) -> (email: String?, organization: String?) {
        guard let data = FileManager.default.contents(atPath: stateFile.path),
            let state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let account = state["oauthAccount"] as? [String: Any]
        else { return (nil, nil) }
        func text(_ key: String) -> String? {
            (account[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        return (text("emailAddress"), text("organizationName"))
    }
}
