import Foundation
import KovanCore
import Testing

@testable import KovanAgents

/// A throwaway profile directory; nothing here touches a real `~/.claude`.
private struct TemporaryProfile {
    let directory: URL
    var settings: URL { directory.appendingPathComponent("settings.json") }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var profile: AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: "Test", badgeLetter: "T", colorToken: "account.teal",
            provider: .anthropic, agent: .claudeCode, configDirectory: directory)
    }

    func write(_ text: String) throws {
        try Data(text.utf8).write(to: settings)
    }

    func read() throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

private func commands(_ settings: [String: Any], _ event: String) -> [String] {
    let groups = (settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
    return groups.flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
}

@Suite("Claude Code hook installation")
struct ClaudeHookInstallerTests {
    private let adapter = ClaudeCodeAdapter()

    @Test("into an empty profile: every event, the status line, no backup")
    func emptyProfile() throws {
        let temporary = try TemporaryProfile()
        defer { temporary.remove() }

        let report = try adapter.installHooks(into: temporary.profile, options: HookInstallOptions())
        let settings = try temporary.read()

        #expect(report.before == nil)
        #expect(report.isChange)
        #expect(report.backupFile == nil)
        #expect(report.events == ClaudeCodeAdapter.hookEvents)
        for event in ClaudeCodeAdapter.hookEvents {
            #expect(commands(settings, event) == ["\"${KOVAN_HOOK:-true}\" claude \(event)"])
        }
        let hooks = try #require(settings["hooks"] as? [String: [[String: Any]]])
        #expect(hooks["PreToolUse"]?.first?["matcher"] as? String == "*")
        #expect(hooks["Stop"]?.first?["matcher"] == nil)
        let statusLine = try #require(settings["statusLine"] as? [String: String])
        #expect(statusLine["type"] == "command")
        #expect(
            statusLine["command"]
                == #"if [ -x "${KOVAN_HOOK:-}" ]; then "$KOVAN_HOOK" claude StatusLine; else true; fi"#)
    }

    @Test("the user's hooks, other settings and status line survive, and the status line is chained")
    func preservesUserConfiguration() throws {
        let temporary = try TemporaryProfile()
        defer { temporary.remove() }
        try temporary.write(
            #"""
            {
              "model": "opus",
              "permissions": { "allow": ["Bash(npm test:*)"] },
              "hooks": {
                "PreToolUse": [{ "matcher": "Bash", "hooks": [{ "type": "command", "command": "~/bin/audit.sh" }] }],
                "PostCompact": [{ "hooks": [{ "type": "command", "command": "echo compacted" }] }]
              },
              "statusLine": { "type": "command", "command": "echo 'it''s fine'", "padding": 2 }
            }
            """#)

        let report = try adapter.installHooks(into: temporary.profile, options: HookInstallOptions())
        let settings = try temporary.read()

        #expect(settings["model"] as? String == "opus")
        #expect((settings["permissions"] as? [String: [String]])?["allow"] == ["Bash(npm test:*)"])
        #expect(commands(settings, "PreToolUse") == ["~/bin/audit.sh", "\"${KOVAN_HOOK:-true}\" claude PreToolUse"])
        #expect(commands(settings, "PostCompact") == ["echo compacted"])
        let command = try #require((settings["statusLine"] as? [String: Any])?["command"] as? String)
        #expect(command.contains(#"--chain 'echo '\''it'\'''\''s fine'\'''"#))
        #expect(command.hasSuffix("else echo 'it''s fine'; fi"))
        // The backup is the file as the user had it.
        let backup = try #require(report.backupFile)
        #expect(try String(contentsOf: backup, encoding: .utf8) == report.before)
    }

    @Test("installing twice changes nothing the second time")
    func idempotent() throws {
        let temporary = try TemporaryProfile()
        defer { temporary.remove() }
        try temporary.write(#"{"statusLine":{"type":"command","command":"my-status"}}"#)

        _ = try adapter.installHooks(into: temporary.profile, options: HookInstallOptions())
        let first = try String(contentsOf: temporary.settings, encoding: .utf8)
        let second = try adapter.installHooks(into: temporary.profile, options: HookInstallOptions())

        #expect(!second.isChange)
        #expect(try String(contentsOf: temporary.settings, encoding: .utf8) == first)
        // The chain still points at the user's command, not at Kovan's own.
        #expect(first.contains("--chain 'my-status'"))
        #expect(first.components(separatedBy: "claude StatusLine").count == 2)
    }

    @Test("a dry run reports the change and writes nothing")
    func dryRun() throws {
        let temporary = try TemporaryProfile()
        defer { temporary.remove() }

        let report = try adapter.installHooks(into: temporary.profile, options: HookInstallOptions(dryRun: true))

        #expect(report.isChange)
        #expect(report.after.contains("claude SessionStart"))
        #expect(!FileManager.default.fileExists(atPath: temporary.settings.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.directory.path).isEmpty)
    }

    @Test("a settings file that is not valid JSON is refused and left untouched")
    func corruptFile() throws {
        let temporary = try TemporaryProfile()
        defer { temporary.remove() }
        try temporary.write("{ \"hooks\": ")

        #expect(throws: AgentAdapterError.unreadableConfiguration(path: temporary.settings.path)) {
            try adapter.installHooks(into: temporary.profile, options: HookInstallOptions())
        }
        #expect(try String(contentsOf: temporary.settings, encoding: .utf8) == "{ \"hooks\": ")
    }

    @Test("with approvals from Kovan the permission hook waits and gets a longer timeout")
    func decisionTimeout() throws {
        let temporary = try TemporaryProfile()
        defer { temporary.remove() }

        _ = try adapter.installHooks(
            into: temporary.profile, options: HookInstallOptions(decisionTimeoutMilliseconds: 120_000))
        let settings = try temporary.read()

        #expect(
            commands(settings, "PermissionRequest") == [
                "\"${KOVAN_HOOK:-true}\" claude PermissionRequest --decision-timeout 120000"
            ])
        let hooks = try #require(settings["hooks"] as? [String: [[String: Any]]])
        let handler = try #require((hooks["PermissionRequest"]?.first?["hooks"] as? [[String: Any]])?.first)
        #expect(handler["timeout"] as? Int == 125)
        let informational = try #require((hooks["Stop"]?.first?["hooks"] as? [[String: Any]])?.first)
        #expect(informational["timeout"] as? Int == 5)
    }

    @Test("uninstalling removes only Kovan's entries and restores the user's status line")
    func uninstall() throws {
        let temporary = try TemporaryProfile()
        defer { temporary.remove() }
        let original =
            #"{"hooks":{"PreToolUse":[{"hooks":[{"command":"~/bin/audit.sh","type":"command"}],"matcher":"Bash"}]},"#
            + #""model":"opus","statusLine":{"command":"my-status","padding":2,"type":"command"}}"#
        try temporary.write(original)
        _ = try adapter.installHooks(into: temporary.profile, options: HookInstallOptions())

        let report = try adapter.uninstallHooks(from: temporary.profile, options: HookInstallOptions())
        let settings = try temporary.read()

        #expect(report.isChange)
        #expect(!report.after.contains("KOVAN_HOOK"))
        let expected = try #require(try JSONSerialization.jsonObject(with: Data(original.utf8)) as? NSDictionary)
        #expect(NSDictionary(dictionary: settings) == expected)
        #expect(
            !FileManager.default.fileExists(
                atPath: temporary.directory.appendingPathComponent(".kovan-hooks.json").path))

        // A second removal is a no-op.
        #expect(try !adapter.uninstallHooks(from: temporary.profile, options: HookInstallOptions()).isChange)
    }

    @Test("uninstalling from a profile that only had Kovan's hooks leaves no hooks and no status line")
    func uninstallFromEmpty() throws {
        let temporary = try TemporaryProfile()
        defer { temporary.remove() }
        _ = try adapter.installHooks(into: temporary.profile, options: HookInstallOptions())

        _ = try adapter.uninstallHooks(from: temporary.profile, options: HookInstallOptions())
        let settings = try temporary.read()

        #expect(settings["hooks"] == nil)
        #expect(settings["statusLine"] == nil)
    }

    @Test("outside Kovan the hook commands do nothing and the user's status line still runs")
    func commandsOutsideKovan() throws {
        let temporary = try TemporaryProfile()
        defer { temporary.remove() }
        try temporary.write(#"{"statusLine":{"type":"command","command":"printf 'user %s' status"}}"#)
        _ = try adapter.installHooks(into: temporary.profile, options: HookInstallOptions())
        let settings = try temporary.read()
        let hook = try #require(commands(settings, "Stop").first)
        let statusLine = try #require((settings["statusLine"] as? [String: Any])?["command"] as? String)

        #expect(try shell(hook, environment: [:]) == (0, ""))
        #expect(try shell(statusLine, environment: [:]) == (0, "user status"))

        // Inside Kovan the bridge is called with the user's command as the chain argument.
        let fake = temporary.directory.appendingPathComponent("fake-hook")
        try Data("#!/bin/sh\nprintf '%s|' \"$@\"\n".utf8).write(to: fake)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let inside = try shell(statusLine, environment: ["KOVAN_HOOK": fake.path])
        #expect(inside == (0, "claude|StatusLine|--chain|printf 'user %s' status|"))
        #expect(try shell(hook, environment: ["KOVAN_HOOK": fake.path]) == (0, "claude|Stop|"))
    }

    private func shell(_ command: String, environment: [String: String]) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = environment.merging(["PATH": "/usr/bin:/bin"]) { value, _ in value }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        let text = String(bytes: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (process.terminationStatus, text)
    }

    @Test("shell quoting survives single quotes")
    func quoting() {
        #expect(ClaudeHookInstaller.shellQuoted("plain") == "'plain'")
        #expect(ClaudeHookInstaller.shellQuoted("it's") == #"'it'\''s'"#)
    }

    // MARK: Regressions found in review

    private func statusLine(_ settings: [String: Any]) -> String? {
        (settings["statusLine"] as? [String: Any])?["command"] as? String
    }

    @Test(
        "a status line the user sets after the first install is chained by later installs and comes back on removal"
    )
    func statusLineSetLater() throws {
        let profile = try TemporaryProfile()
        defer { profile.remove() }
        try adapter.installHooks(into: profile.profile, options: HookInstallOptions())

        // The user replaces Kovan's status line with their own.
        var settings = try profile.read()
        settings["statusLine"] = ["type": "command", "command": "my-status --fancy"]
        try JSONSerialization.data(withJSONObject: settings).write(to: profile.settings)

        try adapter.installHooks(into: profile.profile, options: HookInstallOptions())
        #expect(try statusLine(profile.read())?.contains("--chain 'my-status --fancy'") == true)

        // A further install — for example to turn deciding in Kovan on — must keep the chain.
        try adapter.installHooks(
            into: profile.profile, options: HookInstallOptions(decisionTimeoutMilliseconds: 60_000))
        #expect(try statusLine(profile.read())?.contains("--chain 'my-status --fancy'") == true)

        try adapter.uninstallHooks(from: profile.profile, options: HookInstallOptions())
        #expect(try statusLine(profile.read()) == "my-status --fancy")
    }

    @Test("the backup keeps the user's own file through reinstalls and removal")
    func backupKeepsTheOriginal() throws {
        let profile = try TemporaryProfile()
        defer { profile.remove() }
        let original = "{\n  \"model\" : \"opus\"\n}\n"
        try profile.write(original)
        let backup = profile.directory.appendingPathComponent("settings.json.kovan-backup")

        let first = try adapter.installHooks(into: profile.profile, options: HookInstallOptions())
        #expect(first.backupFile == backup)
        #expect(try String(contentsOf: backup, encoding: .utf8) == original)

        let second = try adapter.installHooks(
            into: profile.profile, options: HookInstallOptions(decisionTimeoutMilliseconds: 60_000))
        #expect(second.isChange)
        #expect(second.backupFile == nil)
        try adapter.uninstallHooks(from: profile.profile, options: HookInstallOptions())

        #expect(try String(contentsOf: backup, encoding: .utf8) == original)
    }

    @Test("removal from a profile without a settings file creates none")
    func uninstallCreatesNothing() throws {
        let profile = try TemporaryProfile()
        defer { profile.remove() }

        let report = try adapter.uninstallHooks(from: profile.profile, options: HookInstallOptions())

        #expect(report.before == nil)
        #expect(!FileManager.default.fileExists(atPath: profile.settings.path))
    }

    @Test("a failed tool call is reported too, so an approval given in the terminal is not left waiting")
    func toolFailureHook() throws {
        let profile = try TemporaryProfile()
        defer { profile.remove() }
        try adapter.installHooks(into: profile.profile, options: HookInstallOptions())

        #expect(try commands(profile.read(), "PostToolUseFailure").count == 1)
    }
}
