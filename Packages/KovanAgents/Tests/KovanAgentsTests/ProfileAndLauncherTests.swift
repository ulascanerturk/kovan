import Foundation
import KovanCore
import Testing

@testable import KovanAgents

private struct FakeSecrets: SecretStore {
    var values: [String: String] = [:]

    func read(_ ref: KeychainRef) throws -> String? { values[ref.account] }
    func write(_ value: String, for ref: KeychainRef) throws {}
    func delete(_ ref: KeychainRef) throws {}
}

@Suite("Profile directories")
struct ProfileDirectoriesTests {
    private func temporaryBase() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("kovan-profiles-\(UUID().uuidString)")
    }

    @Test(
        "display names become ASCII directory names",
        arguments: [
            ("Şirket", "sirket"), ("Kişisel Hesap", "kisisel-hesap"), ("IŞIK  Öğün!", "isik-ogun"),
            ("OpenAI (API)", "openai-api"), ("  ", "profil"), ("日本", "profil"),
        ]
    )
    func slug(name: String, expected: String) {
        #expect(ProfileDirectories.slug(name) == expected)
    }

    @Test("a profile directory is proposed under the base, per agent, avoiding existing ones")
    func proposal() throws {
        let base = temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let directories = ProfileDirectories(baseDirectory: base)

        let first = directories.proposedDirectory(displayName: "Şirket", agent: .claudeCode)
        #expect(first.path == base.appendingPathComponent("sirket/claude").path)
        try directories.create(first)
        let permissions = try FileManager.default.attributesOfItem(atPath: first.path)[.posixPermissions] as? Int
        #expect(permissions == 0o700)

        let second = directories.proposedDirectory(displayName: "şirket", agent: .codex)
        #expect(second.path == base.appendingPathComponent("sirket-2/codex").path)
    }

    @Test("only directories inside the base directory can be removed")
    func removal() throws {
        let base = temporaryBase()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kovan-outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: base)
            try? FileManager.default.removeItem(at: outside)
        }
        let directories = ProfileDirectories(baseDirectory: base)
        let inside = directories.proposedDirectory(displayName: "Test", agent: .claudeCode)
        try directories.create(inside)

        #expect(throws: ProfileDirectoryError.outsideBaseDirectory(outside.path)) { try directories.remove(outside) }
        #expect(throws: ProfileDirectoryError.self) {
            try directories.remove(base.appendingPathComponent("../\(outside.lastPathComponent)"))
        }
        #expect(FileManager.default.fileExists(atPath: outside.path))

        try directories.remove(inside)
        #expect(!FileManager.default.fileExists(atPath: inside.path))
    }
}

@Suite("Agent launcher")
struct AgentLauncherTests {
    private let reference = KeychainRef(service: "app.kovan.account", account: "profile-1")

    @Test("the command runs through the login shell, with the plan's environment over the session's")
    func spawnSpec() throws {
        let plan = AgentLaunchPlan(
            command: ["claude", "--model", "claude-opus-5-5"],
            environment: ["CLAUDE_CONFIG_DIR": "/tmp/kovan/sirket/claude", "TERM": "xterm-kovan"],
            secretEnvironment: ["ANTHROPIC_API_KEY": reference])
        let launcher = AgentLauncher(secrets: FakeSecrets(values: ["profile-1": "sk-test-value"]))

        let spec = try launcher.spawnSpec(
            for: plan, shellPath: "/bin/zsh", baseEnvironment: ["TERM": "xterm-256color", "KOVAN_SESSION_ID": "s"],
            workingDirectory: URL(fileURLWithPath: "/tmp"))

        #expect(spec.executable == "/bin/zsh")
        #expect(spec.argv0 == "-zsh")
        #expect(spec.arguments == ["-i", "-c", "exec claude --model claude-opus-5-5"])
        #expect(spec.workingDirectory.path == "/tmp")
        #expect(
            spec.environment == [
                "TERM": "xterm-kovan", "KOVAN_SESSION_ID": "s", "CLAUDE_CONFIG_DIR": "/tmp/kovan/sirket/claude",
                "ANTHROPIC_API_KEY": "sk-test-value",
            ])
    }

    @Test("a missing secret stops the launch and the error names only the variable")
    func missingSecret() {
        let plan = AgentLaunchPlan(command: ["gemini"], secretEnvironment: ["GEMINI_API_KEY": reference])
        let launcher = AgentLauncher(secrets: FakeSecrets())

        #expect(throws: AgentLaunchError.missingSecret(variable: "GEMINI_API_KEY")) {
            try launcher.spawnSpec(
                for: plan, shellPath: "/bin/zsh", baseEnvironment: [:], workingDirectory: URL(fileURLWithPath: "/tmp"))
        }
        #expect(
            AgentLaunchError.missingSecret(variable: "GEMINI_API_KEY").errorDescription?.contains("GEMINI_API_KEY")
                == true)
    }

    @Test("arguments with spaces, quotes and shell characters reach the program unchanged")
    func quotingRoundTrip() throws {
        let arguments = ["a b", "it's", "$HOME", "x;rm -rf /", "", "düz-metin", "*.swift"]
        let plan = AgentLaunchPlan(command: ["/usr/bin/printf", "%s\\n"] + arguments)
        let spec = try AgentLauncher(secrets: FakeSecrets()).spawnSpec(
            for: plan, shellPath: "/bin/sh", baseEnvironment: ["HOME": "/nonexistent"],
            workingDirectory: URL(fileURLWithPath: "/tmp"))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", try #require(spec.arguments.last)]
        process.environment = ["HOME": "/nonexistent", "PATH": "/usr/bin:/bin"]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let text = String(bytes: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        #expect(process.terminationStatus == 0)
        #expect(text == arguments.joined(separator: "\n") + "\n")
    }
}
