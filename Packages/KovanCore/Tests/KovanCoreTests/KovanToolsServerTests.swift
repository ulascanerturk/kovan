import Foundation
import Testing

@testable import KovanCore

@Suite("KovanToolsServer")
struct KovanToolsServerTests {
    @Test("the Claude Code form is one line of JSON that names the server, its program and its arguments")
    func claudeConfiguration() throws {
        let text = KovanToolsServer.claudeConfiguration
        #expect(!text.contains("\n"))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let server = try #require((object["mcpServers"] as? [String: Any])?["kovan"] as? [String: Any])
        #expect(server["command"] as? String == "/bin/sh")
        #expect(server["args"] as? [String] == ["-c", #"exec "${KOVAN_CLI:-kovan}" mcp"#])
    }

    @Test("the Codex forms are TOML values: quotes inside a string are escaped")
    func tomlValues() {
        #expect(KovanToolsServer.tomlCommand == #""/bin/sh""#)
        #expect(KovanToolsServer.tomlArguments == #"["-c", "exec \"${KOVAN_CLI:-kovan}\" mcp"]"#)
        #expect(
            KovanToolsServer.tomlEnvironmentVariables
                == #"["KOVAN_CLI", "KOVAN_SESSION_ID", "KOVAN_TOKEN", "KOVAN_SOCKET"]"#)
        #expect(KovanToolsServer.shellArguments == #"-c 'exec "${KOVAN_CLI:-kovan}" mcp'"#)
    }
}
