import Foundation
import KovanCore
import Testing

@testable import Kovan

/// What remote machine profiles take from this Mac (ADR-0035).
@Suite("Remote host services")
struct RemoteHostServicesTests {
    private func temporaryHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-ssh-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent(".ssh", isDirectory: true), withIntermediateDirectories: true)
        return home
    }

    @Test("a tab's process is the system ssh with the profile's arguments and a terminal's environment")
    func spawnSpec() {
        let host = RemoteHost(
            displayName: "Üretim", host: "prod", user: "deploy", port: 2222, identityFile: "~/.ssh/id_ed25519",
            reconnects: true)
        let inherited = ["PATH": "/usr/bin:/bin", "SSH_AUTH_SOCK": "/tmp/agent.sock", "KOVAN_TOKEN": "leftover"]
        let spec = RemoteHostServices.spawnSpec(for: host, inherited: inherited, appVersion: "9.9.9")

        #expect(spec.executable == "/usr/bin/ssh")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(
            spec.arguments == [
                "-p", "2222", "-i", "\(home)/.ssh/id_ed25519", "-o", "ServerAliveInterval=30", "-o",
                "ServerAliveCountMax=3", "deploy@prod",
            ])
        #expect(spec.workingDirectory.path == home)
        // The agent socket of the user's ssh-agent reaches ssh; nothing of the event bridge does.
        #expect(spec.environment["SSH_AUTH_SOCK"] == "/tmp/agent.sock")
        #expect(spec.environment["TERM"] == "xterm-256color")
        #expect(!spec.environment.keys.contains { $0.hasPrefix("KOVAN_") })
    }

    @Test("the Host names of ~/.ssh/config are read from the given home; without a home nothing is read")
    func configHosts() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try "Host prod staging\n  User deploy\nHost *\n".write(
            to: home.appendingPathComponent(".ssh/config"), atomically: true, encoding: .utf8)

        #expect(RemoteHostServices.configHosts(home: home) == ["prod", "staging"])
        #expect(RemoteHostServices.configHosts(home: nil).isEmpty)
    }

    @Test("a home without an ssh configuration, or with one that is not text, offers nothing")
    func missingOrOddConfig() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(RemoteHostServices.configHosts(home: home).isEmpty)

        try Data([0xFF, 0xFE, 0x00, 0x48]).write(to: home.appendingPathComponent(".ssh/config"))
        #expect(RemoteHostServices.configHosts(home: home).isEmpty)
    }

    @Test("the development scenario reads the remote machines to connect to")
    func scenario() throws {
        let scenario = try #require(DevelopmentScenario.current(["KOVAN_AUTOSTART_REMOTE": "127.0.0.1:1, prod ,:9"]))
        #expect(scenario.remotes.map(\.host) == ["127.0.0.1", "prod"])
        #expect(scenario.remotes.map(\.port) == [1, nil])
        #expect(DevelopmentScenario.current(["KOVAN_AUTOSTART_REMOTE": " "]) == nil)
    }
}
