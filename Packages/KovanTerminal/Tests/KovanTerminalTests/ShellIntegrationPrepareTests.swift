import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

@Suite("Shell integration: scripts and prepare", .serialized)
struct ShellIntegrationPrepareTests {
    private static let fishPath: String? = ["/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/usr/bin/fish"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    private func exitStatus(_ executable: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func bundled(_ name: String) throws -> String {
        let directory = try #require(ShellIntegration.bundledDirectory)
        return directory.appendingPathComponent(name).path
    }

    private func spec(
        _ shell: String, argv0: String? = nil, arguments: [String] = [], environment: [String: String] = [:]
    )
        -> SpawnSpec
    {
        SpawnSpec(
            executable: shell, argv0: argv0, arguments: arguments,
            workingDirectory: FileManager.default.temporaryDirectory, environment: environment)
    }

    // MARK: Syntax

    @Test("zsh accepts the integration script and the startup stubs")
    func zshSyntax() throws {
        for name in ["kovan.zsh", "zsh/zshenv", "zsh/zprofile", "zsh/zshrc", "zsh/zlogin"] {
            #expect(try exitStatus("/bin/zsh", ["-n", bundled(name)]) == 0, "zsh -n \(name)")
        }
    }

    @Test("bash accepts the integration script and the rcfile")
    func bashSyntax() throws {
        for name in ["kovan.bash", "bash-rcfile.bash"] {
            #expect(try exitStatus("/bin/bash", ["-n", bundled(name)]) == 0, "bash -n \(name)")
        }
    }

    @Test("fish accepts the integration script", .enabled(if: fishPath != nil, "fish is not installed"))
    func fishSyntax() throws {
        let fish = try #require(Self.fishPath)
        #expect(try exitStatus(fish, ["--no-execute", bundled("kovan.fish")]) == 0)
    }

    // MARK: Installation

    @Test("prepare installs every file below the support directory and nowhere else")
    func installsOnlyBelowSupport() throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let support = scratch.file("support")

        _ = try ShellIntegration.prepare(spec: spec("/bin/zsh"), shell: "/bin/zsh", supportDirectory: support)

        let root = support.appendingPathComponent("shell-integration")
        for item in ShellIntegrationInstaller.layout {
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(item.installed).path), "\(item)")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.url.path) == ["support"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: support.path) == ["shell-integration"])
        let leftovers = FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []
        #expect(!leftovers.contains { $0.hasSuffix(".tmp") })
    }

    @Test("prepare is idempotent: same spec, untouched files; a changed script is refreshed")
    func idempotent() throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let support = scratch.file("support")
        let script = support.appendingPathComponent("shell-integration/kovan.zsh")

        let first = try ShellIntegration.prepare(spec: spec("/bin/zsh"), shell: "/bin/zsh", supportDirectory: support)
        let modified = try #require(
            try FileManager.default.attributesOfItem(atPath: script.path)[.modificationDate] as? Date)
        let second = try ShellIntegration.prepare(spec: spec("/bin/zsh"), shell: "/bin/zsh", supportDirectory: support)
        #expect(first == second)
        #expect(try FileManager.default.attributesOfItem(atPath: script.path)[.modificationDate] as? Date == modified)

        // A prepared spec prepared again does not wrap itself.
        let again = try ShellIntegration.prepare(spec: first, shell: "/bin/zsh", supportDirectory: support)
        #expect(again == first)

        try "stale".write(to: script, atomically: true, encoding: .utf8)
        _ = try ShellIntegration.prepare(spec: spec("/bin/zsh"), shell: "/bin/zsh", supportDirectory: support)
        #expect(try String(contentsOf: script, encoding: .utf8).contains("Kovan shell integration for zsh"))
    }

    @Test("an unknown shell is returned unchanged and writes nothing")
    func unknownShell() throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let support = scratch.file("support")
        let original = spec("/bin/sh", environment: ["A": "b"])

        #expect(try ShellIntegration.prepare(spec: original, shell: "/bin/sh", supportDirectory: support) == original)
        #expect(
            try ShellIntegration.prepare(spec: original, shell: "/usr/bin/nu", supportDirectory: support) == original)
        #expect(!FileManager.default.fileExists(atPath: support.path))
    }

    // MARK: Per-shell spec changes

    @Test("zsh: ZDOTDIR points at the stubs and a user ZDOTDIR is handed over")
    func zshEnvironment() throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let stubs = scratch.file("support/shell-integration/zsh").path

        let plain = try ShellIntegration.prepare(
            spec: spec("/bin/zsh", argv0: "-zsh"), shell: "/bin/zsh", supportDirectory: scratch.file("support"))
        #expect(plain.environment["ZDOTDIR"] == stubs)
        #expect(plain.environment["KOVAN_USER_ZDOTDIR"] == nil)
        #expect(plain.argv0 == "-zsh" && plain.arguments.isEmpty)

        let custom = try ShellIntegration.prepare(
            spec: spec("/bin/zsh", environment: ["ZDOTDIR": "/Users/someone/.config/zsh"]), shell: "/bin/zsh",
            supportDirectory: scratch.file("support"))
        #expect(custom.environment["ZDOTDIR"] == stubs)
        #expect(custom.environment["KOVAN_USER_ZDOTDIR"] == "/Users/someone/.config/zsh")
    }

    @Test("bash: --rcfile is added; a login shell becomes a plain one that logs in through the rcfile")
    func bashArguments() throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let support = scratch.file("support")
        let rcfile = support.appendingPathComponent("shell-integration/bash-rcfile.bash").path

        let login = try ShellIntegration.prepare(
            spec: spec("/bin/bash", argv0: "-bash"), shell: "/bin/bash", supportDirectory: support)
        #expect(login.arguments == ["--rcfile", rcfile])
        #expect(login.argv0 == "bash")
        #expect(login.environment["KOVAN_BASH_LOGIN"] == "1")

        let interactive = try ShellIntegration.prepare(
            spec: spec("/bin/bash", arguments: ["-l", "-i"]), shell: "/bin/bash", supportDirectory: support)
        #expect(interactive.arguments == ["--rcfile", rcfile, "-i"])
        #expect(interactive.environment["KOVAN_BASH_LOGIN"] == "1")

        let plain = try ShellIntegration.prepare(spec: spec("/bin/bash"), shell: "/bin/bash", supportDirectory: support)
        #expect(plain.arguments == ["--rcfile", rcfile])
        #expect(plain.environment["KOVAN_BASH_LOGIN"] == nil)
        #expect(
            try ShellIntegration.prepare(spec: plain, shell: "/bin/bash", supportDirectory: support) == plain)

        for incompatible in [["-c", "echo hi"], ["--posix"], ["--norc"], ["--rcfile", "/x"]] {
            let command = spec("/bin/bash", arguments: incompatible)
            #expect(
                try ShellIntegration.prepare(spec: command, shell: "/bin/bash", supportDirectory: support) == command)
        }
    }

    @Test("fish: Kovan's directory goes first on XDG_DATA_DIRS and the defaults stay reachable")
    func fishEnvironment() throws {
        let scratch = try ScratchDirectory()
        defer { scratch.remove() }
        let support = scratch.file("support")
        let xdg = support.appendingPathComponent("shell-integration/xdg").path

        let plain = try ShellIntegration.prepare(
            spec: spec("/opt/homebrew/bin/fish"), shell: "/opt/homebrew/bin/fish", supportDirectory: support)
        #expect(plain.environment["XDG_DATA_DIRS"] == "\(xdg):/usr/local/share:/usr/share")

        let custom = try ShellIntegration.prepare(
            spec: spec("/usr/bin/fish", environment: ["XDG_DATA_DIRS": "/opt/share"]), shell: "/usr/bin/fish",
            supportDirectory: support)
        #expect(custom.environment["XDG_DATA_DIRS"] == "\(xdg):/opt/share")
        #expect(
            try ShellIntegration.prepare(spec: custom, shell: "/usr/bin/fish", supportDirectory: support) == custom)
        let installed = support.appendingPathComponent("shell-integration/xdg/fish/vendor_conf.d/kovan.fish")
        #expect(FileManager.default.fileExists(atPath: installed.path))
    }

    @Test("shells are recognised by file name, with or without the login dash")
    func shellNames() {
        #expect(ShellIntegration.Shell(executable: "/bin/zsh") == .zsh)
        #expect(ShellIntegration.Shell(executable: "-bash") == .bash)
        #expect(ShellIntegration.Shell(executable: "/opt/homebrew/bin/fish") == .fish)
        #expect(ShellIntegration.Shell(executable: "/bin/sh") == nil)
    }
}
