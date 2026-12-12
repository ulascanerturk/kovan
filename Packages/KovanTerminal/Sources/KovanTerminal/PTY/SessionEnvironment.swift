import Darwin
import Foundation
import KovanCore

/// What ties a child process to its Kovan session on the event bridge.
public struct SessionLink: Sendable, Equatable {
    /// The session identifier hook events carry.
    public var sessionID: UUID
    /// The per-session token that authenticates hook events.
    public var token: String
    /// Path of the event bridge socket.
    public var socketPath: String
    /// Absolute path of the `kovan-hook` binary.
    public var hookPath: String
    /// Absolute path of the `kovan` CLI, when the app carries one (design §11.5).
    public var cliPath: String?

    /// Creates a link.
    public init(sessionID: UUID, token: String, socketPath: String, hookPath: String, cliPath: String? = nil) {
        self.sessionID = sessionID
        self.token = token
        self.socketPath = socketPath
        self.hookPath = hookPath
        self.cliPath = cliPath
    }

    /// A fresh random 128-bit token, base64url-encoded without padding.
    public static func makeToken() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Builds the environment of a session's child process (design: "Ortam değişkenleri").
public enum SessionEnvironment {
    /// Variables of the parent that are never passed on: they describe another terminal or an older session.
    private static let droppedPrefixes = ["KOVAN_", "ITERM_", "TERM_SESSION", "TERMINFO", "TERMCAP"]

    /// Builds the complete environment for a child.
    /// - Parameters:
    ///   - inherited: the environment to start from, normally Kovan's own. It must not contain secrets.
    ///   - link: the session's event bridge identity; nil for a process that must not report events.
    ///   - appVersion: reported as `TERM_PROGRAM_VERSION`.
    ///   - overrides: profile variables (isolation directory, non-secret extras, secrets read from the
    ///     Keychain). They win over everything else and exist only in the returned dictionary.
    public static func make(
        inherited: [String: String],
        link: SessionLink?,
        appVersion: String,
        overrides: [String: String] = [:]
    ) -> [String: String] {
        var environment = inherited.filter { entry in
            !droppedPrefixes.contains { entry.key.hasPrefix($0) }
        }
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "Kovan"
        environment["TERM_PROGRAM_VERSION"] = appVersion
        if environment["LANG"] == nil {
            environment["LANG"] = defaultLanguage()
        }
        if let link {
            environment["KOVAN_SESSION_ID"] = link.sessionID.uuidString
            environment["KOVAN_TOKEN"] = link.token
            environment["KOVAN_SOCKET"] = link.socketPath
            environment["KOVAN_HOOK"] = link.hookPath
            if let cliPath = link.cliPath {
                environment["KOVAN_CLI"] = cliPath
                environment["PATH"] = appending(
                    directory: (cliPath as NSString).deletingLastPathComponent, to: environment["PATH"])
            }
        }
        environment.merge(overrides) { _, override in override }
        return environment
    }

    /// The search path with `directory` at its end: the user's own commands keep coming first.
    static func appending(directory: String, to path: String?) -> String {
        let current = path.flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if current.split(separator: ":").contains(where: { $0 == directory }) { return current }
        return current + ":" + directory
    }

    /// `<language>_<REGION>.UTF-8` from the system locale, or `en_US.UTF-8`.
    static func defaultLanguage(locale: Locale = .current) -> String {
        guard let language = locale.language.languageCode?.identifier, let region = locale.region?.identifier else {
            return "en_US.UTF-8"
        }
        return "\(language)_\(region).UTF-8"
    }
}

/// The user's login shell.
public enum LoginShell {
    /// Absolute path of the login shell from the user database, or `/bin/zsh`.
    public static func path() -> String {
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell else { return "/bin/zsh" }
        let path = String(cString: shell)
        return path.isEmpty ? "/bin/zsh" : path
    }

    /// A specification that starts the login shell in login mode (`argv[0]` begins with a dash).
    public static func spawnSpec(
        workingDirectory: URL,
        environment: [String: String],
        initialSize: TerminalSize = .standard
    ) -> SpawnSpec {
        let shell = path()
        return SpawnSpec(
            executable: shell,
            argv0: "-" + URL(fileURLWithPath: shell).lastPathComponent,
            workingDirectory: workingDirectory,
            environment: environment,
            initialSize: initialSize
        )
    }
}
