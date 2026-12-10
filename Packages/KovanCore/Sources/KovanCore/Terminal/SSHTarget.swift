import Foundation

/// The machine an interactive `ssh` command in a terminal is connected to, as far as Kovan needs it to
/// open a short read-only connection of its own (the remote explorer, ADR-0016).
///
/// Built from the command line of the foreground `ssh` process; kept in memory only, never logged or
/// stored.
public struct SSHTarget: Sendable, Hashable {
    /// The destination exactly as the user wrote it: `host`, `user@host`, an alias of the ssh
    /// configuration or an `ssh://` URL.
    public var destination: String
    /// Connection options of the user's command line that are repeated for Kovan's own connection, in
    /// their original order (`-p 2222`, `-i key`, `-J jump`, `-F file`, permitted `-o` options …).
    public var options: [String]

    /// Creates a target.
    public init(destination: String, options: [String] = []) {
        self.destination = destination
        self.options = options
    }

    /// The same machine, logging in as `user`: the user part of the destination (`user@host`,
    /// `ssh://user@host:port`) is replaced or added and `-l` options are dropped — a user on the
    /// command line wins over the `User` of the ssh configuration.
    public func replacingUser(_ user: String) -> SSHTarget {
        var options: [String] = []
        var index = 0
        while index < self.options.count {
            if self.options[index] == "-l" {
                index += 2
                continue
            }
            options.append(self.options[index])
            index += 1
        }
        let scheme = "ssh://"
        let hasScheme = destination.hasPrefix(scheme)
        let rest = hasScheme ? String(destination.dropFirst(scheme.count)) : destination
        let host =
            rest.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).last.map(String.init) ?? rest
        return SSHTarget(destination: (hasScheme ? scheme : "") + user + "@" + host, options: options)
    }

    /// Whether a name can be a remote user name Kovan passes on (`sudo -u`, `~user`, `user@host`):
    /// letters, digits, `_`, `.`, `-`, not starting with `-`, at most 64 characters.
    public static func isValidUserName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64, !name.hasPrefix("-") else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII
                && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "." || scalar == "-")
        }
    }

    /// A short label for the user: the destination without an `ssh://` scheme.
    public var displayName: String {
        destination.hasPrefix("ssh://") ? String(destination.dropFirst("ssh://".count)) : destination
    }
}

/// Reads an `ssh` command line (OpenSSH option grammar).
public enum SSHCommandLine {
    /// Options without an argument that are repeated for Kovan's connection.
    static let keptFlags: Set<Character> = ["4", "6", "C"]
    /// Options with an argument that are repeated for Kovan's connection.
    static let keptValueOptions: Set<Character> = ["B", "b", "c", "F", "i", "J", "l", "m", "o", "P", "p", "S"]
    /// Options with an argument that are dropped (forwarding, logging, escape character, …).
    static let droppedValueOptions: Set<Character> = ["D", "E", "e", "I", "L", "O", "Q", "R", "W", "w"]
    /// Options that mean the command does not open a remote shell at all.
    static let nonShellFlags: Set<Character> = ["G", "N", "V"]
    /// Options that take a value and mean the command does not open a remote shell.
    static let nonShellValueOptions: Set<Character> = ["O", "Q", "W"]

    /// `-o` keys (lowercased) that are never repeated: they forward ports or agents, run local or remote
    /// commands, change the multiplexing role or the batch behaviour Kovan relies on.
    static let droppedConfigKeys: Set<String> = [
        "batchmode", "clearallforwardings", "controlmaster", "controlpersist", "dynamicforward",
        "exitonforwardfailure", "forkafterauthentication", "forwardagent", "forwardx11", "forwardx11timeout",
        "forwardx11trusted", "localcommand", "localforward", "permitlocalcommand", "remotecommand",
        "remoteforward", "requesttty", "sessiontype", "stdinnull", "tunnel", "tunneldevice",
    ]

    /// The target of an ssh command line, or nil when the command does not open a remote shell (`-N`,
    /// `-W`, `-O`, `-G`, …) or names no destination.
    ///
    /// - Parameter arguments: the argument vector, the program name first.
    public static func parse(_ arguments: [String]) -> SSHTarget? {
        guard let program = arguments.first, isSSH(program) else { return nil }
        var options: [String] = []
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" {
                index += 1
                break
            }
            guard argument.hasPrefix("-"), argument.count > 1 else { break }
            // A cluster such as `-4Cp2222`: flags until an option that takes a value.
            var characters = Array(argument.dropFirst())
            while let option = characters.first {
                characters.removeFirst()
                if nonShellFlags.contains(option) { return nil }
                let takesValue = keptValueOptions.contains(option) || droppedValueOptions.contains(option)
                guard takesValue else {
                    if keptFlags.contains(option) { options.append("-\(option)") }
                    continue
                }
                if nonShellValueOptions.contains(option) { return nil }
                let value: String
                if !characters.isEmpty {
                    value = String(characters)
                    characters.removeAll()
                } else {
                    index += 1
                    guard index < arguments.count else { return nil }
                    value = arguments[index]
                }
                if keptValueOptions.contains(option), keeps(option, value) {
                    options.append("-\(option)")
                    options.append(value)
                }
            }
            index += 1
        }
        guard index < arguments.count else { return nil }
        let destination = arguments[index]
        guard !destination.isEmpty, !destination.hasPrefix("-"), !destination.contains(where: \.isNewline)
        else { return nil }
        return SSHTarget(destination: destination, options: options)
    }

    /// Whether a program path names OpenSSH's client.
    static func isSSH(_ program: String) -> Bool {
        (program as NSString).lastPathComponent == "ssh"
    }

    /// Whether an option with its value is repeated; `-o` values are filtered by key.
    static func keeps(_ option: Character, _ value: String) -> Bool {
        guard option == "o" else { return true }
        let key = value.split(whereSeparator: { $0 == "=" || $0 == " " || $0 == "\t" }).first.map(String.init)
        guard let key, !key.isEmpty else { return false }
        return !droppedConfigKeys.contains(key.lowercased())
    }
}
