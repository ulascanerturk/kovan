import Foundation
import Testing

@testable import KovanCore

/// Remote machine profiles: what can be saved and the `ssh` command a profile stands for (ADR-0035).
@Suite("Remote host profiles")
struct RemoteHostTests {
    private func host(_ change: (inout RemoteHost) -> Void = { _ in }) -> RemoteHost {
        var host = RemoteHost(displayName: "Üretim API", host: "api.example.com")
        change(&host)
        return host
    }

    // MARK: Validation

    @Test("a plain profile is valid; texts are trimmed and empty fields become nil")
    func normalized() {
        let profile = host {
            $0.displayName = "  Üretim API "
            $0.host = " api.example.com\n"
            $0.user = "  "
            $0.identityFile = " ~/.ssh/id_ed25519 "
            $0.startDirectory = ""
            $0.startCommand = "\t"
        }
        #expect(profile.validationIssues(among: []).isEmpty)
        let saved = profile.normalized
        #expect(saved.displayName == "Üretim API")
        #expect(saved.host == "api.example.com")
        #expect(saved.user == nil)
        #expect(saved.identityFile == "~/.ssh/id_ed25519")
        #expect(saved.startDirectory == nil)
        #expect(saved.startCommand == nil)
    }

    @Test("an empty name and an empty machine are reported")
    func emptyFields() {
        let issues = host {
            $0.displayName = " "
            $0.host = ""
        }.validationIssues(among: [])
        #expect(issues == [.emptyName, .emptyHost])
    }

    @Test(
        "a machine that ssh could read as an option, or that holds a user, is refused",
        arguments: ["-oProxyCommand=evil", "-J", "a b", "a\tb", "user@host", "host\nother", "a\u{7}b"])
    func invalidHost(_ value: String) {
        #expect(host { $0.host = value }.validationIssues(among: []) == [.invalidHost])
        #expect(!RemoteHost.isValidHost(value))
    }

    @Test(
        "names, addresses and aliases are machines",
        arguments: ["api.example.com", "10.0.0.7", "fe80::1%en0", "[2001:db8::1]", "üretim", "prod_db-1"])
    func validHost(_ value: String) {
        #expect(host { $0.host = value }.validationIssues(among: []).isEmpty)
    }

    @Test("a machine name longer than 255 characters is refused")
    func longHost() {
        #expect(host { $0.host = String(repeating: "a", count: 256) }.validationIssues(among: []) == [.invalidHost])
        #expect(host { $0.host = String(repeating: "a", count: 255) }.validationIssues(among: []).isEmpty)
    }

    @Test("user, port, key file, directory and command are checked")
    func otherFields() {
        #expect(host { $0.user = "-lroot" }.validationIssues(among: []) == [.invalidUser])
        #expect(host { $0.user = "a b" }.validationIssues(among: []) == [.invalidUser])
        #expect(host { $0.user = "deploy" }.validationIssues(among: []).isEmpty)
        #expect(host { $0.port = 0 }.validationIssues(among: []) == [.invalidPort])
        #expect(host { $0.port = 65_536 }.validationIssues(among: []) == [.invalidPort])
        #expect(host { $0.port = 65_535 }.validationIssues(among: []).isEmpty)
        #expect(host { $0.identityFile = "-oProxyCommand=x" }.validationIssues(among: []) == [.invalidIdentityFile])
        #expect(host { $0.identityFile = "a\nb" }.validationIssues(among: []) == [.invalidIdentityFile])
        #expect(host { $0.identityFile = "/Users/ada/My Keys/id" }.validationIssues(among: []).isEmpty)
        #expect(host { $0.startDirectory = "a\nb" }.validationIssues(among: []) == [.invalidStartDirectory])
        #expect(host { $0.startCommand = "a\nb" }.validationIssues(among: []) == [.invalidStartCommand])
        #expect(host { $0.startCommand = "tmux new -A -s 'ana oturum'" }.validationIssues(among: []).isEmpty)
    }

    @Test("two profiles cannot share a name, compared with Turkish letter case; a profile is not its own duplicate")
    func duplicateName() {
        let existing = RemoteHost(displayName: "IŞIK", host: "a")
        #expect(host { $0.displayName = "ışık" }.validationIssues(among: [existing]) == [.duplicateName])
        #expect(host { $0.displayName = "isik" }.validationIssues(among: [existing]).isEmpty)
        #expect(existing.validationIssues(among: [existing]).isEmpty)
    }

    // MARK: Command

    @Test("a plain profile is ssh and the machine; a user makes user@machine")
    func plainCommand() {
        #expect(host().sshArguments() == ["api.example.com"])
        #expect(host { $0.user = "deploy" }.sshArguments() == ["deploy@api.example.com"])
        #expect(host { $0.user = "deploy" }.destination == "deploy@api.example.com")
        #expect(host().remoteCommand == nil)
    }

    @Test("port, key and keep-alive options come before the destination, in a fixed order")
    func options() {
        let profile = host {
            $0.user = "deploy"
            $0.port = 2222
            $0.identityFile = "~/.ssh/id_ed25519"
            $0.reconnects = true
        }
        #expect(
            profile.sshArguments(homeDirectory: "/Users/ada") == [
                "-p", "2222", "-i", "/Users/ada/.ssh/id_ed25519", "-o", "ServerAliveInterval=30", "-o",
                "ServerAliveCountMax=3", "deploy@api.example.com",
            ])
        // Without a home directory the path is left for ssh to expand.
        #expect(profile.sshArguments().contains("~/.ssh/id_ed25519"))
        #expect(profile.address == "deploy@api.example.com:2222")
        // The keep-alive options belong to a profile that reconnects only.
        #expect(!host { $0.port = 2222 }.sshArguments().contains("-o"))
    }

    @Test("a start directory or command asks for a terminal and becomes one remote command")
    func remoteCommand() throws {
        let profile = host {
            $0.startDirectory = "~/projeler/kovan"
            $0.startCommand = "tmux new -A -s main"
        }
        let arguments = profile.sshArguments()
        #expect(arguments.prefix(2) == ["-t", "api.example.com"])
        #expect(arguments.count == 3)
        let command = try #require(profile.remoteCommand)
        #expect(arguments[2] == command)
        #expect(command.hasPrefix("sh -c '"))
        #expect(command.hasSuffix(" kovan '~/projeler/kovan' 'tmux new -A -s main'"))
        // The script is fixed text that can sit in single quotes.
        #expect(!RemoteHost.remoteScript.contains("'"))
    }

    @Test("quotes in a directory or a command cannot end the word they are in")
    func quoting() {
        #expect(RemoteHost.shellQuoted("it's") == #"'it'\''s'"#)
        #expect(RemoteHost.shellQuoted("") == "''")
        #expect(RemoteHost.shellQuoted("$(rm -rf ~); `x`") == "'$(rm -rf ~); `x`'")
    }

    @Test("the remote explorer's target is the destination with the port and the key, nothing else")
    func target() throws {
        let profile = host {
            $0.user = "deploy"
            $0.port = 2222
            $0.identityFile = "/keys/id"
            $0.reconnects = true
            $0.startCommand = "htop"
        }
        let target = try #require(profile.target())
        #expect(target.destination == "deploy@api.example.com")
        #expect(
            target.options == [
                "-p", "2222", "-i", "/keys/id", "-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=3",
            ])
    }

    @Test("a profile survives encoding")
    func coding() throws {
        let profile = host {
            $0.user = "deploy"
            $0.port = 22
            $0.connectsAtLaunch = true
            $0.reconnects = true
            $0.sortIndex = 3
        }
        let data = try JSONEncoder().encode(profile)
        #expect(try JSONDecoder().decode(RemoteHost.self, from: data) == profile)
    }
}

#if os(macOS)
    /// Runs the remote command the way the remote side does — the login shell is handed the command
    /// text — against shells of this Mac.
    @Suite("Remote host start command, run by real shells")
    struct RemoteHostScriptTests {
        /// Runs `shell -c command` with a home directory and a login shell and returns what it printed.
        private func run(_ command: String, outerShell: String, home: URL) throws -> (output: String, status: Int32) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: outerShell)
            process.arguments = ["-c", command]
            process.environment = ["HOME": home.path, "SHELL": "/bin/sh", "PATH": "/usr/bin:/bin"]
            process.currentDirectoryURL = URL(fileURLWithPath: "/")
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            process.standardInput = FileHandle.nullDevice
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (String(data: data, encoding: .utf8) ?? "", process.terminationStatus)
        }

        private func temporaryHome() throws -> URL {
            let home = FileManager.default.temporaryDirectory
                .appendingPathComponent("kovan-remote-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent("işler/it's here", isDirectory: true), withIntermediateDirectories: true
            )
            return home.resolvingSymlinksInPath()
        }

        @Test(
            "the directory is entered — with ~, spaces and a quote — and the command runs there",
            arguments: ["/bin/sh", "/bin/zsh", "/bin/bash"])
        func directoryAndCommand(_ outerShell: String) throws {
            let home = try temporaryHome()
            defer { try? FileManager.default.removeItem(at: home) }
            let profile = RemoteHost(
                displayName: "a", host: "b", startDirectory: "~/işler/it's here", startCommand: "pwd; echo \"$0-$#\"")
            let result = try run(try #require(profile.remoteCommand), outerShell: outerShell, home: home)
            let lines = result.output.split(separator: "\n").map(String.init)
            #expect(lines.first == home.appendingPathComponent("işler/it's here").path)
            #expect(result.status == 0)
        }

        @Test("a command alone runs in the directory the login starts in; a directory alone starts a login shell there")
        func oneOfTheTwo() throws {
            let home = try temporaryHome()
            defer { try? FileManager.default.removeItem(at: home) }
            let commandOnly = RemoteHost(displayName: "a", host: "b", startCommand: "echo merhaba")
            #expect(
                try run(try #require(commandOnly.remoteCommand), outerShell: "/bin/sh", home: home).output
                    == "merhaba\n")

            // The login shell reads its commands from the (empty) input and ends; it started in the directory.
            let directoryOnly = RemoteHost(displayName: "a", host: "b", startDirectory: "~")
            #expect(try run(try #require(directoryOnly.remoteCommand), outerShell: "/bin/sh", home: home).status == 0)
        }

        @Test("a directory that does not exist ends the command with an error, before anything runs")
        func missingDirectory() throws {
            let home = try temporaryHome()
            defer { try? FileManager.default.removeItem(at: home) }
            let profile = RemoteHost(displayName: "a", host: "b", startDirectory: "~/yok", startCommand: "echo ran")
            let result = try run(try #require(profile.remoteCommand), outerShell: "/bin/sh", home: home)
            #expect(result.output.isEmpty)
            #expect(result.status != 0)
            #expect(result.status != ReconnectPolicy.connectionFailureStatus, "not mistaken for a dropped connection")
        }

        @Test("text in the fields is data: nothing in a directory or a command name is run by the outer shell")
        func noInjection() throws {
            let home = try temporaryHome()
            defer { try? FileManager.default.removeItem(at: home) }
            let marker = home.appendingPathComponent("pwned")
            let profile = RemoteHost(
                displayName: "a", host: "b", startDirectory: "'; touch \(marker.path); echo '",
                startCommand: "echo ran")
            let result = try run(try #require(profile.remoteCommand), outerShell: "/bin/sh", home: home)
            #expect(!FileManager.default.fileExists(atPath: marker.path))
            #expect(result.status != 0, "the odd directory does not exist")
        }
    }
#endif
