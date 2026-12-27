import Darwin
import Foundation
import KovanCore
import KovanIPC
import KovanIPCWire
import Testing

@testable import KovanCLI

/// `kovan mcp` (ADR-0030): the JSON-RPC surface and the translation of tool calls into control requests.
@Suite("kovan mcp")
struct MCPServerTests {
    private let environment = [
        "KOVAN_SESSION_ID": "7E0C1D2A-0000-4000-8000-000000000001", "KOVAN_TOKEN": "token",
        "KOVAN_SOCKET": "/tmp/kovan-test.sock",
    ]

    /// What one line was answered with, and the request it sent.
    private struct Exchange {
        var reply: [String: Any]?
        var sent: ControlRequest?

        var result: [String: Any]? { reply?["result"] as? [String: Any] }
        var errorCode: Int? { (reply?["error"] as? [String: Any])?["code"] as? Int }
        /// The text of a tool result.
        var text: String? { ((result?["content"] as? [[String: Any]])?.first)?["text"] as? String }
        var isError: Bool? { result?["isError"] as? Bool }
    }

    private func exchange(
        _ line: String, environment: [String: String]? = nil,
        answer: Result<ControlOutcome, ClientError> = .success(.done([:]))
    ) -> Exchange {
        let server = MCPServer(environment: environment ?? self.environment, currentDirectory: "/tmp/proje")
        var sent: ControlRequest?
        let reply = server.handle(line: line) { request, _ throws(ClientError) in
            sent = request
            return try answer.get()
        }
        let object = reply.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]
        if let reply { #expect(!reply.contains("\n"), "one message per line") }
        return Exchange(reply: object, sent: sent)
    }

    private func call(
        _ tool: String, _ arguments: String = "{}", environment: [String: String]? = nil,
        answer: Result<ControlOutcome, ClientError> = .success(.done([:]))
    ) -> Exchange {
        exchange(
            #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(arguments)}}"#,
            environment: environment, answer: answer)
    }

    // MARK: Protocol

    @Test("initialize answers with the revision asked for when it is spoken, else the newest; tools are announced")
    func initialize() {
        let known = exchange(
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#
        )
        #expect(known.reply?["id"] as? Int == 1 && known.reply?["jsonrpc"] as? String == "2.0")
        #expect(known.result?["protocolVersion"] as? String == "2025-03-26")
        #expect((known.result?["capabilities"] as? [String: Any])?["tools"] != nil)
        #expect((known.result?["serverInfo"] as? [String: Any])?["name"] as? String == "kovan")
        #expect((known.result?["instructions"] as? String)?.contains("browser_snapshot") == true)
        let future = exchange(
            #"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#)
        #expect(future.result?["protocolVersion"] as? String == MCPServer.protocolVersions[0])
        #expect(future.reply?["id"] as? String == "a", "the identifier comes back as it was sent")
        #expect(known.sent == nil, "nothing reaches Kovan before a tool is called")
    }

    @Test("notifications get no answer; an unknown method, a broken line and a message without a method get errors")
    func framing() {
        #expect(exchange(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#).reply == nil)
        #expect(exchange("").reply == nil && exchange("   ").reply == nil)
        #expect(exchange(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#).result?.isEmpty == true)
        // Agent CLIs probe before they initialize; an empty result lets them go on.
        #expect(exchange(#"{"jsonrpc":"2.0","id":3,"method":"server/discover"}"#).result?.isEmpty == true)
        #expect(exchange(#"{"jsonrpc":"2.0","id":3,"method":"resources/list"}"#).errorCode == -32601)
        #expect(exchange("not json").errorCode == -32700)
        #expect(exchange(#"{"jsonrpc":"2.0","id":4}"#).errorCode == -32600)
        #expect(
            exchange(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"shell_exec"}}"#).errorCode
                == -32602)
    }

    @Test("the tools are the kovan commands, each with a schema; nothing else is offered")
    func toolList() throws {
        let listed = exchange(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        let tools = try #require(listed.result?["tools"] as? [[String: Any]])
        #expect(
            tools.compactMap { $0["name"] as? String } == [
                "browser_open", "browser_snapshot", "browser_click", "browser_fill", "browser_press", "browser_wait",
                "browser_reload", "browser_back", "browser_console", "browser_screenshot", "browser_tabs",
                "browser_tab",
                "browser_close",
                "new_tab", "notify", "set_purpose", "status",
            ])
        for tool in tools {
            let schema = try #require(tool["inputSchema"] as? [String: Any])
            #expect(schema["type"] as? String == "object")
            #expect((tool["description"] as? String)?.isEmpty == false)
        }
        let fill = try #require(
            tools.first { $0["name"] as? String == "browser_fill" }?["inputSchema"] as? [String: Any])
        #expect(Set(fill["required"] as? [String] ?? []) == ["ref", "text"])
        #expect(listed.sent == nil)
    }

    // MARK: Tool calls

    @Test("a tool call becomes the control request the command line would send, for this session")
    func translation() {
        let open = call(
            "browser_open", #"{"address":"3000"}"#,
            answer: .success(
                .done([
                    "action": .text("open"), "url": .text("http://localhost:3000/"), "title": .text("Uygulama"),
                    "loaded": .flag(true),
                ])))
        #expect(open.sent?.command == "browser")
        #expect(open.sent?.arguments == ["action": .text("open"), "address": .text("3000")])
        #expect(open.sent?.session.raw.uuidString == "7E0C1D2A-0000-4000-8000-000000000001")
        #expect(open.sent?.token == "token")
        #expect(open.isError == false && open.text == "opened Uygulama — http://localhost:3000/")

        let fill = call("browser_fill", #"{"ref":"e3","text":"  a b ","submit":true,"extra":1}"#)
        #expect(
            fill.sent?.arguments
                == ["action": .text("fill"), "ref": .text("e3"), "text": .text("  a b "), "submit": .flag(true)])
        #expect(call("browser_fill", #"{"ref":"e3","text":""}"#).sent?.arguments["text"] == .text(""))
        #expect(
            call("browser_wait", #"{"text":"Hoş geldin","timeout":2.5}"#).sent?.arguments
                == ["action": .text("wait"), "text": .text("Hoş geldin"), "timeout": .text("2.5")])
        #expect(call("browser_close").sent?.arguments == ["action": .text("close")])

        let tab = call("new_tab", #"{"profile":"Şirket","split":"right","background":true}"#)
        #expect(tab.sent?.command == "new")
        #expect(
            tab.sent?.arguments == [
                "profile": .text("Şirket"), "split": .text("right"), "background": .flag(true),
                "cwd": .text("/tmp/proje"),
            ])
        #expect(
            call("notify", #"{"message":"bitti","title":"CI"}"#).sent?.arguments == [
                "body": .text("bitti"), "title": .text("CI"),
            ])
        #expect(call("set_purpose", #"{"purpose":"test"}"#).sent?.arguments == ["purpose": .text("test")])
        #expect(call("status").sent?.command == "status")
    }

    @Test("a screenshot reaches the model as a picture; the options become fields (ADR-0039)")
    func pictures() {
        let shot = call(
            "browser_screenshot",
            answer: .success(
                .done([
                    "action": .text("screenshot"), "image": .text("AQID"), "width": .text("2"), "height": .text("1"),
                ])))
        let content = shot.result?["content"] as? [[String: Any]]
        #expect(content?.count == 2 && content?.first?["text"] as? String == "a picture of the page, 2×1")
        #expect(content?.last?["type"] as? String == "image" && content?.last?["data"] as? String == "AQID")
        #expect(content?.last?["mimeType"] as? String == "image/jpeg")
        #expect(
            call("browser_open", #"{"address":"3000","new_tab":true,"snapshot":true}"#).sent?.arguments == [
                "action": .text("open"), "address": .text("3000"), "newTab": .flag(true), "snapshot": .flag(true),
            ])
    }

    @Test("a snapshot comes back as the page tree; what Kovan refuses comes back as an error with its code")
    func results() {
        let snapshot = call(
            "browser_snapshot",
            answer: .success(
                .done([
                    "action": .text("snapshot"), "snapshot": .text("- button \"Kaydet\" [ref=e1]"),
                    "title": .text("Ayarlar"),
                    "url": .text("http://localhost:3000/"), "truncated": .flag(false),
                ])))
        #expect(snapshot.isError == false)
        #expect(snapshot.text == "# Ayarlar — http://localhost:3000/\n- button \"Kaydet\" [ref=e1]")

        let stale = call(
            "browser_click", #"{"ref":"e9"}"#, answer: .success(.failed(.noSuchElement, message: "no element e9")))
        #expect(stale.isError == true && stale.text == "no element e9 (noSuchElement)")
        let away = call(
            "browser_snapshot", answer: .success(.failed(.unavailable, message: "not served from this computer")))
        #expect(away.isError == true && away.text?.hasSuffix("(unavailable)") == true)
        let down = call("status", answer: .failure(.cannotConnect))
        #expect(down.isError == true && down.text?.contains("does not answer") == true)
        #expect(call("status", answer: .success(.done([:]))).text?.hasPrefix("Kovan ") == true)
    }

    @Test("arguments of the wrong kind are refused before anything is sent; outside a session nothing is sent")
    func refusals() {
        for (tool, arguments) in [
            ("browser_click", "{}"), ("browser_fill", #"{"ref":"e1"}"#), ("browser_fill", #"{"ref":7,"text":"x"}"#),
            ("browser_fill", #"{"ref":"e1","text":"x","submit":"yes"}"#), ("browser_wait", #"{"timeout":"soon"}"#),
            ("notify", "{}"), ("set_purpose", #"{"purpose":true}"#),
        ] {
            let refused = call(tool, arguments)
            #expect(refused.isError == true && refused.sent == nil, "\(tool) \(arguments)")
            #expect(refused.text?.hasSuffix("(badRequest)") == true)
        }
        let outside = call("status", environment: [:])
        #expect(outside.isError == true && outside.sent == nil)
        #expect(outside.text?.contains("not inside a Kovan session") == true)
    }

    // MARK: Command line

    @Test("kovan mcp serves until its input ends; kovan mcp config prints how to register the server")
    func commandLine() throws {
        var lines = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","#
                + #""params":{"name":"set_purpose","arguments":{"purpose":"auto"}}}"#,
        ]
        var output: [String] = []
        var sent: [ControlRequest] = []
        let status = KovanCommand.run(
            arguments: ["mcp"], environment: environment, currentDirectory: "/tmp", output: { output.append($0) },
            errors: { _ in }, readLine: { lines.isEmpty ? nil : lines.removeFirst() },
            send: { request, _ throws(ClientError) in
                sent.append(request)
                return .done(["purpose": .text("code"), "automatic": .flag(true)])
            })
        #expect(status == KovanCommand.Status.ok)
        #expect(output.count == 2, "two requests, two answers; the notification has none")
        #expect(sent.map(\.command) == ["purpose"])
        #expect(output.last?.contains("purpose: automatic (now code)") == true)

        #expect(try InvocationParser.parse(["mcp"], currentDirectory: "/tmp") == .mcpServe)
        #expect(
            try InvocationParser.parse(["mcp", "config", "codex"], currentDirectory: "/tmp") == .mcpConfig("codex"))
        #expect(throws: UsageError.self) {
            try InvocationParser.parse(["mcp", "config", "vim"], currentDirectory: "/tmp")
        }
        #expect(throws: UsageError.self) { try InvocationParser.parse(["mcp", "serve"], currentDirectory: "/tmp") }
        let codex = try #require(MCPServer.registration(for: "codex"))
        #expect(
            codex.contains("[mcp_servers.kovan]") && codex.contains(#"env_vars = ["KOVAN_CLI", "KOVAN_SESSION_ID""#))
        #expect(
            codex.contains(#"args = ["-c", "exec \"${KOVAN_CLI:-kovan}\" mcp"]"#)
                && codex.contains(#"command = "/bin/sh""#))
        #expect(
            MCPServer.registration(for: "claude")?.hasSuffix(
                #"claude mcp add --scope user kovan -- /bin/sh -c 'exec "${KOVAN_CLI:-kovan}" mcp'"#) == true)
        // The names the server is told to pass on are the ones the session sets and the server reads.
        #expect(
            KovanToolsServer.environmentVariables == [
                Wire.Environment.cli, Wire.Environment.sessionID, Wire.Environment.token, Wire.Environment.socket,
            ])
    }
}

@Suite("kovan mcp against a bridge", .timeLimit(.minutes(1)))
struct MCPBridgeTests {
    @Test("a tool call travels the same socket and checks as the command line")
    func roundTrip() async throws {
        let directory = URL(fileURLWithPath: "/tmp/kovan-mcp-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: directory) }
        let registry = SessionRegistry()
        let session = SessionID(raw: UUID())
        registry.register(session: session, token: "secret")
        var configuration = EventBridgeConfiguration()
        configuration.controlPeerValidator = { peer, claimed in peer == getpid() && claimed == session }
        let socket = directory.appendingPathComponent("kovan.sock")
        let bridge = EventBridge(socketURL: socket, sessions: registry, configuration: configuration)
        try await bridge.start()
        let answering = Task {
            for await request in bridge.controlRequests {
                #expect(request.command == .browser(.click(ref: "e4")))
                request.responder.respond(.done(["action": .text("click"), "ref": .text("e4")]))
            }
        }
        let line =
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","#
            + #""params":{"name":"browser_click","arguments":{"ref":"e4"}}}"#
        func ask(token: String) async -> String? {
            let environment = [
                "KOVAN_SESSION_ID": session.raw.uuidString, "KOVAN_TOKEN": token, "KOVAN_SOCKET": socket.path,
            ]
            return await withCheckedContinuation { continuation in
                // The client's socket I/O blocks: off the cooperative pool the bridge answers on.
                Thread {
                    let server = MCPServer(environment: environment, currentDirectory: "/tmp")
                    continuation.resume(
                        returning: server.handle(line: line) { request, path throws(ClientError) in
                            try ControlClient.send(request, socketPath: path)
                        })
                }.start()
            }
        }
        let done = try #require(await ask(token: "secret"))
        #expect(done.contains(#""isError":false"#) && done.contains("clicked e4"))
        let refused = try #require(await ask(token: "guess"))
        #expect(refused.contains(#""isError":true"#) && refused.contains("(unauthorized)"))
        await bridge.stop()
        answering.cancel()
    }
}
