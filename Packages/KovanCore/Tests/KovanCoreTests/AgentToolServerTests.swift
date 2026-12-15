import Foundation
import Testing

@testable import KovanCore

@Suite("Agent tool servers")
struct AgentToolServerTests {
    private func profile(kovan: Bool = true, devices: Set<DeviceTool> = []) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: "Şirket", badgeLetter: "Ş", colorToken: "account.teal",
            provider: .anthropic, agent: .claudeCode, offersKovanTools: kovan, deviceTools: devices)
    }

    @Test("a profile gives Kovan's server unless it was turned off, then its device tools in a fixed order")
    func launchServers() {
        #expect(profile().launchServers == [.kovan])
        #expect(profile(kovan: false).launchServers.isEmpty)
        #expect(
            profile(devices: [.mobileBuild, .mobile]).launchServers.map(\.name)
                == ["kovan", "mobile-mcp", "MobileBuildMCP"])
        #expect(profile(kovan: false, devices: [.mobile]).launchServers.map(\.name) == ["mobile-mcp"])
    }

    @Test("the device servers are the commands their projects document, with telemetry switched off")
    func deviceServers() {
        let build = DeviceTool.mobileBuild.server
        #expect(build.command == "npx" && build.arguments == ["-y", "mobilebuildmcp@latest", "mcp"])
        #expect(build.environment == ["MOBILEBUILDMCP_SENTRY_DISABLED": "true"])
        let mobile = DeviceTool.mobile.server
        #expect(mobile.command == "npx" && mobile.arguments == ["-y", "@mobilenext/mobile-mcp@latest"])
        #expect(mobile.environment == ["MOBILEMCP_DISABLE_TELEMETRY": "1"])
        #expect(DeviceTool.allCases.allSatisfy { $0.server.environmentVariables.isEmpty })
    }

    @Test("for Claude Code the servers are one line of JSON; without servers there is none")
    func claude() throws {
        #expect(AgentToolServer.claudeConfiguration([]) == nil)
        #expect(AgentToolServer.claudeConfiguration([.kovan]) == KovanToolsServer.claudeConfiguration)
        let text = try #require(
            AgentToolServer.claudeConfiguration(profile(devices: [.mobile, .mobileBuild]).launchServers))
        #expect(!text.contains("\n"))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let servers = try #require(object["mcpServers"] as? [String: [String: Any]])
        #expect(Set(servers.keys) == ["kovan", "mobile-mcp", "MobileBuildMCP"])
        #expect(servers["kovan"]?["env"] == nil)
        #expect(servers["mobile-mcp"]?["command"] as? String == "npx")
        #expect(servers["mobile-mcp"]?["args"] as? [String] == ["-y", "@mobilenext/mobile-mcp@latest"])
        #expect(servers["mobile-mcp"]?["env"] as? [String: String] == ["MOBILEMCP_DISABLE_TELEMETRY": "1"])
        #expect(servers["MobileBuildMCP"]?["args"] as? [String] == ["-y", "mobilebuildmcp@latest", "mcp"])
        #expect(
            servers["MobileBuildMCP"]?["env"] as? [String: String] == ["MOBILEBUILDMCP_SENTRY_DISABLED": "true"])
    }

    @Test("for Codex each server is a set of configuration overrides: names for the session, values for the rest")
    func codex() {
        #expect(AgentToolServer.codexArguments([]).isEmpty)
        #expect(
            AgentToolServer.codexArguments([.kovan]) == [
                "-c", #"mcp_servers.kovan.command="/bin/sh""#,
                "-c", #"mcp_servers.kovan.args=["-c", "exec \"${KOVAN_CLI:-kovan}\" mcp"]"#,
                "-c", #"mcp_servers.kovan.env_vars=["KOVAN_CLI", "KOVAN_SESSION_ID", "KOVAN_TOKEN", "KOVAN_SOCKET"]"#,
            ])
        #expect(
            AgentToolServer.codexArguments([DeviceTool.mobile.server, DeviceTool.mobileBuild.server]) == [
                "-c", #"mcp_servers.mobile-mcp.command="npx""#,
                "-c", #"mcp_servers.mobile-mcp.args=["-y", "@mobilenext/mobile-mcp@latest"]"#,
                "-c", #"mcp_servers.mobile-mcp.env={MOBILEMCP_DISABLE_TELEMETRY = "1"}"#,
                "-c", #"mcp_servers.MobileBuildMCP.command="npx""#,
                "-c", #"mcp_servers.MobileBuildMCP.args=["-y", "mobilebuildmcp@latest", "mcp"]"#,
                "-c", #"mcp_servers.MobileBuildMCP.env={MOBILEBUILDMCP_SENTRY_DISABLED = "true"}"#,
            ])
    }

    @Test("a profile from before device tools has none; a tool this version does not know is left out")
    func decoding() throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: try JSONEncoder().encode(profile(devices: [.mobile])))
                as? [String: Any])
        #expect(object["deviceTools"] as? [String] == ["mobile"])
        object["deviceTools"] = ["mobile", "gelecek"]
        let known = try JSONDecoder().decode(
            AccountProfile.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(known.deviceTools == [.mobile])
        object["deviceTools"] = nil
        let older = try JSONDecoder().decode(
            AccountProfile.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(older.deviceTools.isEmpty)
    }

    @Test("a simulator is booted and shown, or only shown when it runs; an emulator is started by the SDK's tool")
    func deviceCommands() {
        let udid = "7E0C1D2A-0000-4000-8000-000000000001"
        var simulator = LaunchableDevice(kind: .iosSimulator, identifier: udid, name: "iPhone 16", detail: "iOS 18.2")
        #expect(simulator.commands == [["xcrun", "simctl", "boot", udid], ["open", "-a", "Simulator"]])
        #expect(simulator.id == "iosSimulator:\(udid)")
        simulator.isBooted = true
        #expect(simulator.commands == [["open", "-a", "Simulator"]])
        let emulator = LaunchableDevice(
            kind: .androidEmulator, identifier: "Pixel_8", name: "Pixel_8",
            launcher: "/Users/ada/Library/Android/sdk/emulator/emulator")
        #expect(
            emulator.commands == [
                ["/Users/ada/Library/Android/sdk/emulator/emulator", "-avd", "Pixel_8", "-no-window"]
            ])
    }
}
