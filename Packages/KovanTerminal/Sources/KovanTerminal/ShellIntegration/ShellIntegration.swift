import Foundation
import KovanCore

/// Prepares a shell spawn so that the shell loads Kovan's integration script (OSC 7, OSC 133, OSC 2)
/// without any of the user's startup files being edited.
///
/// | shell | how it is loaded |
/// |---|---|
/// | zsh | `ZDOTDIR` points at a directory of stubs that source the user's own files, then Kovan's script |
/// | bash | `--rcfile` points at a file that sources the user's own files, then Kovan's script |
/// | fish | `XDG_DATA_DIRS` gets a directory whose `fish/vendor_conf.d/kovan.fish` fish loads at start |
///
/// The scripts do nothing unless `TERM_PROGRAM` is `Kovan` and `KOVAN_SHELL_INTEGRATION` is not `0`.
public enum ShellIntegration {
    /// Name of the directory that holds everything, inside the support directory.
    public static let directoryName = "shell-integration"

    /// The shells this package knows how to integrate.
    public enum Shell: String, Sendable, CaseIterable {
        case zsh
        case bash
        case fish

        /// The shell an executable path belongs to, by file name (`/bin/zsh`, `-zsh` and `zsh` all match).
        public init?(executable: String) {
            let name = URL(fileURLWithPath: executable).lastPathComponent.drop { $0 == "-" }
            self.init(rawValue: String(name))
        }
    }

    /// Returns `spec` adjusted so that `shell` loads the integration.
    ///
    /// The scripts are installed (or refreshed) below `supportDirectory` first. An unknown shell, or a bash
    /// invocation that cannot be combined with `--rcfile` (`-c`, `--posix`, `--norc`, `--rcfile`, `--init-file`),
    /// is returned unchanged. A spec that was prepared before is returned unchanged too.
    ///
    /// What changes, by shell:
    /// - zsh: `ZDOTDIR` is the stub directory; a `ZDOTDIR` the environment already had is passed on as
    ///   `KOVAN_USER_ZDOTDIR`, which the stubs read and remove.
    /// - bash: `--rcfile <file>` is added to the arguments; for a login shell (`argv0` starting with `-`, or
    ///   `-l` / `--login`) `argv0` loses its dash and `KOVAN_BASH_LOGIN=1` makes the rcfile do the login
    ///   file sequence itself, because bash ignores `--rcfile` in a login shell.
    /// - fish: Kovan's directory is put in front of `XDG_DATA_DIRS`.
    ///
    /// - Parameters:
    ///   - spec: the spawn specification to adjust.
    ///   - shell: absolute path of the shell executable (normally `spec.executable`).
    ///   - supportDirectory: a directory the app owns (for instance below Application Support); the files are
    ///     written to its `shell-integration` subdirectory and nowhere else.
    public static func prepare(spec: SpawnSpec, shell: String, supportDirectory: URL) throws -> SpawnSpec {
        guard let kind = Shell(executable: shell) else { return spec }
        let root = supportDirectory.appendingPathComponent(directoryName, isDirectory: true)
        guard let adjusted = adjust(spec, kind: kind, root: root) else { return spec }
        let installer = ShellIntegrationInstaller(source: try resourceDirectory(), root: root)
        try installer.install()
        return adjusted
    }

    // MARK: Resources

    private static func resourceDirectory() throws -> URL {
        guard let url = Bundle.module.resourceURL?.appendingPathComponent(directoryName, isDirectory: true),
            FileManager.default.fileExists(atPath: url.path)
        else {
            throw ShellIntegrationError.resourcesMissing(directoryName)
        }
        return url
    }

    /// The directory of the bundled scripts, for tests that check the sources themselves.
    static var bundledDirectory: URL? {
        try? resourceDirectory()
    }

    // MARK: Per-shell changes

    /// The adjusted spec, or nil when it must stay as it is.
    private static func adjust(_ spec: SpawnSpec, kind: Shell, root: URL) -> SpawnSpec? {
        switch kind {
        case .zsh: return adjustZsh(spec, root: root)
        case .bash: return adjustBash(spec, root: root)
        case .fish: return adjustFish(spec, root: root)
        }
    }

    private static func adjustZsh(_ spec: SpawnSpec, root: URL) -> SpawnSpec? {
        let directory = root.appendingPathComponent("zsh", isDirectory: true).path
        var result = spec
        if let existing = spec.environment["ZDOTDIR"] {
            if existing == directory { return nil }
            result.environment["KOVAN_USER_ZDOTDIR"] = existing
        }
        result.environment["ZDOTDIR"] = directory
        return result
    }

    private static let incompatibleBashArguments: Set<String> = [
        "-c", "--posix", "--norc", "--rcfile", "--init-file", "--noprofile",
    ]

    private static func adjustBash(_ spec: SpawnSpec, root: URL) -> SpawnSpec? {
        guard !spec.arguments.contains(where: incompatibleBashArguments.contains) else { return nil }
        var result = spec
        let login = (spec.argv0 ?? "").hasPrefix("-") || spec.arguments.contains { $0 == "-l" || $0 == "--login" }
        result.arguments = spec.arguments.filter { $0 != "-l" && $0 != "--login" }
        result.arguments.insert(contentsOf: ["--rcfile", root.appendingPathComponent("bash-rcfile.bash").path], at: 0)
        if login {
            result.argv0 = (spec.argv0 ?? spec.executable).split(separator: "/").last.map {
                String($0.drop { $0 == "-" })
            }
            result.environment["KOVAN_BASH_LOGIN"] = "1"
        }
        return result
    }

    private static func adjustFish(_ spec: SpawnSpec, root: URL) -> SpawnSpec? {
        let directory = root.appendingPathComponent("xdg", isDirectory: true).path
        let existing = spec.environment["XDG_DATA_DIRS"]
        if existing?.split(separator: ":").first.map(String.init) == directory { return nil }
        var result = spec
        // Without an explicit value fish uses the XDG defaults; keep them reachable.
        let inherited = existing.flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/local/share:/usr/share"
        result.environment["XDG_DATA_DIRS"] = directory + ":" + inherited
        return result
    }
}
