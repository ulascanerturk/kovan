import Foundation
import KovanCore
import KovanTerminal

/// What remote machine profiles need from this Mac (ADR-0035): the `ssh` a tab runs and the names of
/// the user's ssh configuration.
enum RemoteHostServices {
    /// The specification of the `ssh` that connects a tab to a profile's machine.
    ///
    /// The user's own OpenSSH client with the profile's arguments — no shell in between. The
    /// environment is a terminal's, without a link to the event bridge: nothing in the tab reports
    /// events, and the session's token does not belong in `ssh`'s environment.
    static func spawnSpec(for host: RemoteHost, inherited: [String: String], appVersion: String) -> SpawnSpec {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return SpawnSpec(
            executable: RemoteDirectoryReader.sshExecutable.path,
            arguments: host.sshArguments(homeDirectory: home.path),
            workingDirectory: home,
            environment: SessionEnvironment.make(inherited: inherited, link: nil, appVersion: appVersion))
    }

    /// The `Host` names of `~/.ssh/config` under a home directory, for the "add from your ssh
    /// configuration" list. Read only, and only its names; at most ``SSHConfigHosts/maxBytes`` of it.
    /// - Parameter home: the home directory to look in; nil reads nothing — an unbundled development
    ///   build never reads the user's real `~/.ssh` (see `DataLocation.accountsHome`).
    static func configHosts(home: URL?) -> [String] {
        guard let home else { return [] }
        let file = home.appendingPathComponent(".ssh/config")
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: SSHConfigHosts.maxBytes),
            let text = String(data: data, encoding: .utf8)
        else { return [] }
        return SSHConfigHosts.parse(text)
    }
}
