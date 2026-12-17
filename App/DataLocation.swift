import Foundation

/// Where Kovan keeps its data and finds its helper.
///
/// The bundled app uses the user's real locations. An unbundled development build keeps everything
/// under one temporary directory, so it can never touch the user's data, profiles or CLI configuration.
struct DataLocation {
    /// Whether this process runs from an app bundle.
    let isBundled: Bool
    /// Database, socket and shell integration files.
    let directory: URL
    /// The configuration directories of account profiles.
    let profilesDirectory: URL
    /// The `kovan-hook` binary, when one is available.
    let hookPath: String?
    /// The `kovan` CLI, when one is available (design §11.5).
    var cliPath: String?
    /// The home directory in which existing agent accounts (`~/.claude-*`) are looked for and can be
    /// linked. The bundled app uses the user's home. An unbundled development build looks only in a
    /// home it was explicitly given — it never reads or links the user's real accounts.
    let accountsHome: URL?

    /// The event bridge socket: `run/kovan.sock` in the data directory. A socket path is limited to
    /// 103 bytes, so a data directory with a long path (a long user name, an override) gets a socket
    /// in the user's private temporary directory instead, named after the data directory.
    var socketURL: URL {
        let standard = directory.appendingPathComponent("run/kovan.sock")
        guard standard.path.utf8.count > Self.socketPathLimit else { return standard }
        // FNV-1a: the same data directory always maps to the same socket.
        let hash = directory.path.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-\(String(hash, radix: 16))", isDirectory: true)
            .appendingPathComponent("kovan.sock")
    }

    private static let socketPathLimit = 103

    static var current: DataLocation {
        make(
            environment: ProcessInfo.processInfo.environment,
            isBundled: Bundle.main.bundleIdentifier != nil, bundleURL: Bundle.main.bundleURL)
    }

    /// The locations for an environment and a kind of build.
    static func make(environment: [String: String], isBundled: Bool, bundleURL: URL) -> DataLocation {
        func override(_ name: String) -> URL? {
            environment[name].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let development = FileManager.default.temporaryDirectory.appendingPathComponent(
            "KovanDevelopment", isDirectory: true)
        let directory =
            override("KOVAN_DATA_DIR") ?? (isBundled ? support.appendingPathComponent("Kovan") : development)
        let profiles =
            override("KOVAN_PROFILES_DIR")
            ?? (isBundled
                ? home.appendingPathComponent(".kovan/profiles") : directory.appendingPathComponent("profiles"))
        let bundledHook = bundleURL.appendingPathComponent("Contents/Helpers/kovan-hook").path
        let hook = [environment["KOVAN_HOOK_PATH"], bundledHook].compactMap { $0 }.first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
        // `HOME` counts for a development build only when it names another directory than the real
        // home: that is a test's or a capture's temporary home.
        let givenHome = override("KOVAN_ACCOUNTS_HOME") ?? override("HOME")
        let accountsHome =
            isBundled
            ? home : givenHome.flatMap { $0.standardizedFileURL.path == home.standardizedFileURL.path ? nil : $0 }
        let bundledCLI = bundleURL.appendingPathComponent("Contents/Helpers/bin/kovan").path
        let cli = [environment["KOVAN_CLI_PATH"], bundledCLI].compactMap { $0 }.first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
        return DataLocation(
            isBundled: isBundled, directory: directory, profilesDirectory: profiles, hookPath: hook,
            cliPath: cli, accountsHome: accountsHome)
    }
}
