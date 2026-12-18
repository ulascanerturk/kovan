import Darwin
import Foundation
import KovanCore
import os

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
        environment["LANG"] = language(inherited: environment["LANG"])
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

    /// The `LANG` of a child: the inherited value when this system has that locale, otherwise
    /// ``defaultLanguage(locale:isInstalled:)``.
    ///
    /// A name the C library does not know leaves every program in the "C" locale: `pbcopy` then reads
    /// UTF-8 text as Mac Roman and puts "ƒü" on the clipboard for "ğ", and the shell's line editor shows
    /// the bytes of a pasted letter instead of the letter.
    static func language(
        inherited: String?,
        locale: Locale = .current,
        isInstalled: (String) -> Bool = isInstalledLocale
    ) -> String {
        if let inherited, isInstalled(inherited) { return inherited }
        return defaultLanguage(locale: locale, isInstalled: isInstalled)
    }

    /// A UTF-8 locale this system has, as close to the user's language and region as it gets:
    /// `<language>_<REGION>.UTF-8`, then the language with its own likely region, then `en_US.UTF-8`.
    ///
    /// macOS lets the user combine any language with any region, but ships a fixed set of C locales:
    /// English in Türkiye is `en_TR`, which does not exist, so the answer there is `en_US.UTF-8`.
    static func defaultLanguage(
        locale: Locale = .current,
        isInstalled: (String) -> Bool = isInstalledLocale
    ) -> String {
        let fallback = "en_US.UTF-8"
        guard let language = locale.language.languageCode?.identifier else { return fallback }
        let likely = Locale.Language(identifier: Locale.Language(identifier: language).maximalIdentifier)
        let candidates = [locale.region?.identifier, likely.region?.identifier]
            .compactMap { $0 }
            .map { "\(language)_\($0).UTF-8" }
        return candidates.first(where: isInstalled) ?? fallback
    }

    /// The answers `isInstalledLocale` has given, behind the lock that lets the C library load one locale
    /// at a time. A process asks about a handful of names: the inherited `LANG` and the candidates.
    private static let installedLocales = OSAllocatedUnfairLock<[String: Bool]>(initialState: [:])

    /// Whether the C library can load `name` for every locale category.
    ///
    /// `newlocale` is not safe to call from two threads at once: loading the collation tables of two
    /// locales together corrupts the heap (seen as a crash in `__collate_load_tables`, macOS 27.2). Every
    /// load therefore happens under one lock, and a name is loaded once per process.
    static func isInstalledLocale(_ name: String) -> Bool {
        // An empty name means "from the environment", which is not a statement about a name.
        guard !name.isEmpty else { return false }
        return installedLocales.withLock { known in
            if let answer = known[name] { return answer }
            let everyCategory =
                LC_COLLATE_MASK | LC_CTYPE_MASK | LC_MESSAGES_MASK | LC_MONETARY_MASK | LC_NUMERIC_MASK | LC_TIME_MASK
            let loaded = newlocale(everyCategory, name, nil)
            if let loaded { freelocale(loaded) }
            known[name] = loaded != nil
            return loaded != nil
        }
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
