import Foundation

/// A remote machine the user connects to over SSH, saved as a profile (ADR-0035).
///
/// A tab opened with a profile runs the user's own `ssh`; Kovan opens no connection of its own. The
/// profile holds no secret: a password or a key's passphrase is asked for by `ssh` in the tab's
/// terminal, and of a key only the path of its file is kept.
public struct RemoteHost: Identifiable, Codable, Sendable, Hashable {
    /// Stable identity.
    public let id: RemoteHostID
    /// Display name, for example "Üretim API".
    public var displayName: String
    /// The machine: a host name, an address or a `Host` alias of the user's ssh configuration.
    public var host: String
    /// The user to log in as; nil leaves it to ssh (the configuration, else the local user name).
    public var user: String?
    /// The port; nil leaves it to ssh.
    public var port: Int?
    /// The path of the private key file (`-i`); the file is never read by Kovan.
    public var identityFile: String?
    /// The directory on the remote machine the shell starts in.
    public var startDirectory: String?
    /// A command run on the remote machine instead of a plain login shell, for example
    /// `tmux new -A -s main`.
    public var startCommand: String?
    /// Whether a tab for this machine connects by itself when Kovan starts.
    public var connectsAtLaunch: Bool
    /// Whether a connection that failed or dropped is tried again (``ReconnectPolicy``).
    public var reconnects: Bool
    /// Position in the list (`remote_host.sort_index`).
    public var sortIndex: Int

    /// Creates a profile.
    public init(
        id: RemoteHostID = RemoteHostID(),
        displayName: String,
        host: String,
        user: String? = nil,
        port: Int? = nil,
        identityFile: String? = nil,
        startDirectory: String? = nil,
        startCommand: String? = nil,
        connectsAtLaunch: Bool = false,
        reconnects: Bool = false,
        sortIndex: Int = 0
    ) {
        self.id = id
        self.displayName = displayName
        self.host = host
        self.user = user
        self.port = port
        self.identityFile = identityFile
        self.startDirectory = startDirectory
        self.startCommand = startCommand
        self.connectsAtLaunch = connectsAtLaunch
        self.reconnects = reconnects
        self.sortIndex = sortIndex
    }

    /// The profile with its texts trimmed and its empty optional fields set to nil, as it is saved.
    public var normalized: RemoteHost {
        func text(_ value: String?) -> String? {
            let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        var copy = self
        copy.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.user = text(user)
        copy.identityFile = text(identityFile)
        copy.startDirectory = text(startDirectory)
        copy.startCommand = text(startCommand)
        return copy
    }

    /// What ssh is given as the destination: `user@host`, or the host alone.
    public var destination: String {
        let fields = normalized
        return fields.user.map { "\($0)@\(fields.host)" } ?? fields.host
    }

    /// A short description of where the profile connects: `user@host`, with `:port` when one is set.
    public var address: String {
        port.map { "\(destination):\($0)" } ?? destination
    }
}

// MARK: Validation

/// A problem with a remote machine profile's fields.
public enum RemoteHostIssue: Equatable, Sendable {
    /// The display name is empty.
    case emptyName
    /// Another profile already has this name.
    case duplicateName
    /// The machine is empty.
    case emptyHost
    /// The machine starts with `-`, holds a space, a control character or an `@`, or is too long.
    case invalidHost
    /// The user is not a plain user name.
    case invalidUser
    /// The port is outside 1…65535.
    case invalidPort
    /// The key file's path starts with `-` or holds a control character.
    case invalidIdentityFile
    /// The start directory holds a control character.
    case invalidStartDirectory
    /// The start command holds a line break or another control character.
    case invalidStartCommand
}

extension RemoteHost {
    /// The longest machine name accepted (a DNS name is at most 253 characters).
    public static let maxHostLength = 255

    /// Whether a text can be the machine of a profile: something `ssh` takes as a destination and
    /// never as an option. The user is a field of its own, so `@` is refused.
    public static func isValidHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= maxHostLength, !host.hasPrefix("-") else { return false }
        return host.unicodeScalars.allSatisfy { scalar in
            scalar != "@" && !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !CharacterSet.controlCharacters.contains(scalar)
        }
    }

    private static func hasControlCharacter(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
        }
    }

    /// Checks this profile against the others. An empty result means the profile can be saved.
    ///
    /// The checks keep a field from being read by `ssh` as an option of its own (ADR-0035).
    /// - Parameter others: every existing profile; the one with this profile's own identifier is skipped.
    public func validationIssues(among others: [RemoteHost]) -> [RemoteHostIssue] {
        let fields = normalized
        var issues: [RemoteHostIssue] = []
        if fields.displayName.isEmpty { issues.append(.emptyName) }
        if fields.host.isEmpty {
            issues.append(.emptyHost)
        } else if !Self.isValidHost(fields.host) {
            issues.append(.invalidHost)
        }
        if let user = fields.user, !SSHTarget.isValidUserName(user) { issues.append(.invalidUser) }
        if let port, !(1...65_535).contains(port) { issues.append(.invalidPort) }
        if let file = fields.identityFile, file.hasPrefix("-") || Self.hasControlCharacter(file) {
            issues.append(.invalidIdentityFile)
        }
        if let directory = fields.startDirectory, Self.hasControlCharacter(directory) {
            issues.append(.invalidStartDirectory)
        }
        if let command = fields.startCommand, Self.hasControlCharacter(command) {
            issues.append(.invalidStartCommand)
        }
        let locale = Locale(identifier: "tr_TR")
        let isTaken = others.contains { other in
            other.id != id
                && other.displayName.compare(fields.displayName, options: [.caseInsensitive], locale: locale)
                    == .orderedSame
        }
        if !fields.displayName.isEmpty, isTaken { issues.append(.duplicateName) }
        return issues
    }
}

// MARK: The ssh command

extension RemoteHost {
    /// `ServerAliveInterval` of a profile that reconnects: with `ServerAliveCountMax` 3, `ssh` ends a
    /// connection that stopped answering after about a minute and a half. Without it a dropped
    /// connection hangs until the user types, and nothing would ever reconnect.
    public static let aliveInterval = 30

    /// What runs on the remote machine when the profile names a start directory or a start command.
    ///
    /// The script is fixed text without a single quote, run by `sh` whatever the user's login shell
    /// is; the directory and the command are its arguments, never part of its text. It enters the
    /// directory (a leading `~` is the home directory), then hands over to the user's login shell —
    /// plain, or running the command, so the command sees the login environment (`PATH`).
    static let remoteScript =
        #"d=$1; c=$2; case $d in "~") d=$HOME;; "~/"*) d=$HOME/${d#"~/"};; esac; "#
        + #"if [ -n "$d" ]; then cd -- "$d" || exit; fi; "#
        + #"if [ -n "$c" ]; then exec "${SHELL:-/bin/sh}" -lc "$c"; else exec "${SHELL:-/bin/sh}" -l; fi"#

    /// A text as one word of a POSIX shell command line: in single quotes, a single quote inside
    /// written as `'\''`.
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// The command line for the remote machine, or nil when the profile asks for a plain login shell.
    public var remoteCommand: String? {
        let fields = normalized
        guard fields.startDirectory != nil || fields.startCommand != nil else { return nil }
        return [
            "sh", "-c", Self.shellQuoted(Self.remoteScript), "kovan",
            Self.shellQuoted(fields.startDirectory ?? ""), Self.shellQuoted(fields.startCommand ?? ""),
        ].joined(separator: " ")
    }

    /// The arguments of the `ssh` that connects to this machine, without the program name.
    ///
    /// `ssh [-p port] [-i key] [-o ServerAliveInterval=30 -o ServerAliveCountMax=3] [-t] destination
    /// [remote command]`. The arguments go to `ssh` as they are — no local shell reads them.
    /// - Parameter homeDirectory: the local home directory, to write a key path that starts with `~/`
    ///   out in full; nil leaves the path as it is.
    public func sshArguments(homeDirectory: String? = nil) -> [String] {
        let fields = normalized
        var arguments: [String] = []
        if let port { arguments += ["-p", String(port)] }
        if var file = fields.identityFile {
            if let homeDirectory, file == "~" || file.hasPrefix("~/") {
                file = homeDirectory + file.dropFirst()
            }
            arguments += ["-i", file]
        }
        if reconnects {
            arguments += ["-o", "ServerAliveInterval=\(Self.aliveInterval)", "-o", "ServerAliveCountMax=3"]
        }
        let remote = remoteCommand
        // A remote command gets no terminal unless one is asked for.
        if remote != nil { arguments.append("-t") }
        arguments.append(destination)
        if let remote { arguments.append(remote) }
        return arguments
    }

    /// The machine as the remote explorer needs it (ADR-0016): the destination with the port and the
    /// key of this profile.
    public func target(homeDirectory: String? = nil) -> SSHTarget? {
        SSHCommandLine.parse(["ssh"] + sshArguments(homeDirectory: homeDirectory))
    }
}
