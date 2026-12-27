import Darwin
import Foundation
import KovanCore
import KovanIPCWire
import Testing

@testable import KovanIPC

@Suite("Control message schema")
struct ControlSchemaTests {
    private let session = SessionID(raw: UUID(uuidString: "7E0C1D2A-0000-4000-8000-000000000001")!)

    @Test("a request survives a round trip; unknown fields are ignored")
    func roundTrip() throws {
        let request = ControlRequest(
            session: session, token: "t", command: "new",
            arguments: ["profile": .text("Şirket"), "background": .flag(true)])
        let line = request.encodedLine()
        #expect(line.last == Wire.lineTerminator)
        #expect(try ControlRequest.decode(line: line.dropLast()) == request)
        let extra =
            #"{"v":1,"type":"control","session":"7E0C1D2A-0000-4000-8000-000000000001","token":"t","#
            + #""command":"status","later":[1]}"#
        #expect(try ControlRequest.decode(line: Data(extra.utf8)).command == "status")
    }

    @Test("a wrong version, type or shape is refused")
    func refused() {
        let base = #""session":"7E0C1D2A-0000-4000-8000-000000000001","token":"t","command":"status""#
        #expect(throws: MessageError.unsupportedVersion(2)) {
            try ControlRequest.decode(line: Data(#"{"v":2,"type":"control",\#(base)}"#.utf8))
        }
        #expect(throws: MessageError.unsupportedType("hook_event")) {
            try ControlRequest.decode(line: Data(#"{"v":1,"type":"hook_event",\#(base)}"#.utf8))
        }
        for broken in [
            #"{"v":1,"type":"control"}"#, #"{"v":1,"type":"control",\#(base),"args":[1]}"#,
            #"{"v":1,"type":"control",\#(base),"args":{"n":3}}"#, "not json",
        ] {
            #expect(throws: MessageError.malformed, "\(broken)") { try ControlRequest.decode(line: Data(broken.utf8)) }
        }
    }

    @Test("commands and their arguments")
    func commands() {
        func parse(_ name: String, _ arguments: [String: ControlValue] = [:]) -> Result<
            ControlCommand, ControlRejection
        > {
            ControlRequest(session: session, token: "t", command: name, arguments: arguments).parsedCommand()
        }
        #expect(
            parse("new", ["profile": .text(" Şirket "), "split": .text("down"), "background": .flag(true)])
                == .success(.newTab(NewTabRequest(profile: "Şirket", split: .down, background: true))))
        #expect(parse("notify", ["body": .text("bitti")]) == .success(.notify(title: nil, body: "bitti")))
        #expect(parse("purpose", ["purpose": .text("auto")]) == .success(.purpose(nil)))
        #expect(parse("purpose", ["purpose": .text("test")]) == .success(.purpose(.test)))
        #expect(parse("status") == .success(.status))
        #expect((try? parse("open").get()) == nil)
        #expect(parse("open").failureCode == .unknownCommand)
        for (name, arguments) in [
            ("new", ["model": ControlValue.text("opus")]), ("new", ["split": .text("left")]),
            ("new", ["background": .text("yes")]), ("new", ["profile": .flag(true)]), ("notify", [:]),
            ("notify", ["body": .text("  ")]), ("purpose", ["purpose": .text("lunch")]), ("purpose", [:]),
        ] {
            #expect(parse(name, arguments).failureCode == .badRequest, "\(name) \(arguments)")
        }
    }

    @Test("browser: tabs, keys and what goes with an action (ADR-0039)")
    func browserPages() {
        func parse(_ arguments: [String: ControlValue]) -> Result<ControlCommand, ControlRejection> {
            ControlRequest(session: session, token: "t", command: "browser", arguments: arguments).parsedCommand()
        }
        func refused(_ arguments: [String: ControlValue]) -> Bool {
            if case .failure(let rejection) = parse(arguments) { rejection.code == .badRequest } else { false }
        }
        #expect(
            parse(["action": .text("open"), "address": .text("3000"), "newTab": .flag(true), "snapshot": .flag(true)])
                == .success(.browser(.open(address: "3000", newTab: true), BrowserOptions(snapshot: true))))
        #expect(
            parse(["action": .text("click"), "ref": .text("e1"), "accept": .flag(true)])
                == .success(.browser(.click(ref: "e1"), BrowserOptions(acceptsDialogs: true))))
        #expect(parse(["action": .text("snapshot"), "ref": .text("e4")]) == .success(.browser(.snapshot(ref: "e4"))))
        #expect(parse(["action": .text("tab"), "tab": .text("t2")]) == .success(.browser(.selectTab("t2"))))
        #expect(parse(["action": .text("close"), "tab": .text("t2")]) == .success(.browser(.close(tab: "t2"))))
        #expect(parse(["action": .text("console")]) == .success(.browser(.console)))
        #expect(
            BrowserKey("Shift+ArrowDown").map {
                parse(["action": .text("press"), "key": .text("Shift+ArrowDown")])
                    == .success(.browser(.press(key: $0, ref: nil)))
            } == true)
        #expect(refused(["action": .text("press"), "key": .text("Launch")]))
        #expect(refused(["action": .text("press")]))
        #expect(refused(["action": .text("tab")]))
        #expect(refused(["action": .text("tab"), "tab": .text("2")]))
        #expect(refused(["action": .text("console"), "snapshot": .flag(true)]))
        #expect(refused(["action": .text("wait"), "accept": .flag(true)]))
        #expect(refused(["action": .text("click"), "ref": .text("e1"), "snapshot": .text("yes")]))
    }

    @Test(
        "keys: characters, names and modifiers",
        arguments: [
            ("a", "a", []), ("+", "+", []), ("Control++", "+", ["Control"]), ("Space", " ", []),
            ("Control+Shift+Enter", "Enter", ["Control", "Shift"]), ("ş", "ş", []),
        ] as [(String, String, Set<String>)])
    func keys(text: String, key: String, modifiers: Set<String>) {
        #expect(BrowserKey(text)?.key == key && BrowserKey(text)?.modifiers == modifiers)
    }

    @Test("what is no key", arguments: ["", " ", "\n", "Hyper+a", "enter", "Control+", "ab"])
    func noKeys(text: String) {
        #expect(BrowserKey(text) == nil)
    }

    @Test("browser actions and their arguments (ADR-0029)")
    func browserActions() {
        func parse(_ arguments: [String: ControlValue]) -> Result<ControlCommand, ControlRejection> {
            ControlRequest(session: session, token: "t", command: "browser", arguments: arguments).parsedCommand()
        }
        #expect(parse(["action": .text("open")]) == .success(.browser(.open(address: nil))))
        #expect(
            parse(["action": .text("open"), "address": .text(" 3000 ")]) == .success(.browser(.open(address: "3000"))))
        #expect(parse(["action": .text("snapshot")]) == .success(.browser(.snapshot())))
        #expect(parse(["action": .text("close")]) == .success(.browser(.close())))
        #expect(parse(["action": .text("click"), "ref": .text("e12")]) == .success(.browser(.click(ref: "e12"))))
        // The text of a fill is taken as written; an empty one clears the field.
        #expect(
            parse(["action": .text("fill"), "ref": .text("e3"), "text": .text("  a b "), "submit": .flag(true)])
                == .success(.browser(.fill(ref: "e3", text: "  a b ", submit: true))))
        #expect(
            parse(["action": .text("fill"), "ref": .text("e3"), "text": .text("")])
                == .success(.browser(.fill(ref: "e3", text: "", submit: false))))
        #expect(parse(["action": .text("wait")]) == .success(.browser(.wait(.loaded, timeout: 5))))
        #expect(
            parse(["action": .text("wait"), "text": .text("Hoş geldin"), "timeout": .text("2.5")])
                == .success(.browser(.wait(.text("Hoş geldin"), timeout: 2.5))))
        #expect(
            parse(["action": .text("wait"), "gone": .text("Yükleniyor"), "timeout": .text("60")])
                == .success(.browser(.wait(.gone("Yükleniyor"), timeout: 8))), "the wait is capped")
        #expect(
            parse(["action": .text("wait"), "url": .text("/panel")])
                == .success(.browser(.wait(.url("/panel"), timeout: 5))))
        let long = String(repeating: "x", count: BrowserAction.maximumText + 1)
        for arguments: [String: ControlValue] in [
            [:], ["action": .text("eval")], ["action": .text("click")], ["action": .text("click"), "ref": .text("12")],
            ["action": .text("click"), "ref": .text("e1; drop")],
            ["action": .text("click"), "ref": .text("e12345678")],
            ["action": .text("fill"), "ref": .text("e1")],
            ["action": .text("fill"), "ref": .text("e1"), "text": .text(long)],
            ["action": .text("fill"), "ref": .text("e1"), "text": .text("a"), "submit": .text("yes")],
            ["action": .text("wait"), "text": .text("a"), "gone": .text("b")],
            ["action": .text("wait"), "timeout": .text("soon")], ["action": .text("wait"), "timeout": .text("-1")],
        ] {
            #expect(parse(arguments).failureCode == .badRequest, "\(arguments)")
        }
        #expect(BrowserAction.isReference("e1") && BrowserAction.isReference("e999999"))
        #expect(
            !BrowserAction.isReference("e") && !BrowserAction.isReference("x1") && !BrowserAction.isReference("e1a"))
    }

    @Test("results: done with values, failed with a code; anything else is not a result")
    func results() {
        let done = ControlOutcome.done(["session": .text("x"), "split": .flag(false)])
        #expect(ControlResult.decode(line: ControlResult.encodedLine(done).dropLast()) == done)
        let failed = ControlOutcome.failed(.ambiguousProfile, message: "two")
        #expect(ControlResult.decode(line: ControlResult.encodedLine(failed).dropLast()) == failed)
        #expect(ControlResult.decode(line: Data(#"{"v":1,"type":"decision","ok":true}"#.utf8)) == nil)
        #expect(
            ControlResult.decode(line: Data(#"{"v":1,"type":"control_result","ok":false,"error":{"code":"new"}}"#.utf8))
                == .failed(.unavailable, message: ""))
    }
}

extension Result where Failure == ControlRejection {
    fileprivate var failureCode: ControlError? {
        if case .failure(let rejection) = self { return rejection.code }
        return nil
    }
}

@Suite("Control requests on the bridge", .timeLimit(.minutes(1)))
struct ControlBridgeTests {
    /// Sends a control line and returns the answer, off the cooperative pool (`offPool`).
    private func ask(_ rig: TestBridge, _ line: Data) async -> ControlOutcome? {
        let path = rig.socketPath
        return await offPool {
            guard let client = RawClient(path: path) else { return nil }
            defer { client.close() }
            client.send(line)
            return client.readLine().flatMap { ControlResult.decode(line: $0) }
        }
    }

    private func request(_ session: (id: SessionID, token: String), _ command: String = "status") -> Data {
        ControlRequest(session: session.id, token: session.token, command: command).encodedLine()
    }

    @Test("a verified request reaches the app with the caller's pid and is answered once")
    func delivered() async throws {
        let rig = TestBridge { $0.controlPeerValidator = { peer, _ in peer == getpid() } }
        try await rig.start()
        let session = rig.newSession()
        let answering = Task {
            for await event in rig.bridge.controlRequests {
                #expect(event.session == session.id)
                #expect(event.peerPID == getpid())
                #expect(event.command == .status)
                #expect(event.responder.respond(.done(["ok": .flag(true)])))
                #expect(!event.responder.respond(.done([:])), "answered once")
            }
        }
        #expect(await ask(rig, request(session)) == .done(["ok": .flag(true)]))
        #expect(rig.diagnostics.controlAccepted == 1)
        #expect(rig.diagnostics.accepted == 0, "not a hook event")
        answering.cancel()
        await rig.stop()
    }

    @Test("a long answer — a page snapshot — arrives whole although the client reads late")
    func longAnswer() async throws {
        let rig = TestBridge { $0.controlPeerValidator = { _, _ in true } }
        try await rig.start()
        let session = rig.newSession()
        // Far more than the 8 KB a local socket's send buffer holds by default.
        let snapshot = String(repeating: "- button \"Kaydet\" [ref=e1]\n", count: 12_000)
        let answering = Task {
            for await event in rig.bridge.controlRequests {
                event.responder.respond(.done(["snapshot": .text(snapshot), "truncated": .flag(false)]))
            }
        }
        let path = rig.socketPath
        let line = request(session)
        let outcome = await offPool { () -> ControlOutcome? in
            guard let client = RawClient(path: path) else { return nil }
            defer { client.close() }
            client.send(line)
            // The bridge writes without waiting: the answer has to fit before anyone reads.
            usleep(300_000)
            return client.readLine().flatMap { ControlResult.decode(line: $0) }
        }
        #expect(outcome == .done(["snapshot": .text(snapshot), "truncated": .flag(false)]))
        answering.cancel()
        await rig.stop()
    }

    @Test("an unknown session, a wrong token and a caller outside the session are refused before the app")
    func refused() async throws {
        let rig = TestBridge()  // the default control check refuses every caller
        try await rig.start()
        let session = rig.newSession()
        let unauthorized = ControlOutcome.failed(.unauthorized, message: "not a Kovan session")
        #expect(await ask(rig, request((SessionID(), "x"))) == unauthorized)
        #expect(await ask(rig, request((session.id, "wrong"))) == unauthorized)
        #expect(
            await ask(rig, request(session))
                == .failed(.unauthorized, message: "the caller does not run in this session"))
        #expect(rig.diagnostics.rejected[.foreignPeer] == 1)
        #expect(rig.diagnostics.controlAccepted == 0)
        await rig.stop()
    }

    @Test("an unknown command, bad arguments and a line too long are answered by the bridge itself")
    func badRequests() async throws {
        let rig = TestBridge { $0.controlPeerValidator = { _, _ in true } }
        try await rig.start()
        let session = rig.newSession()
        #expect(await ask(rig, request(session, "frobnicate")) == .failed(.unknownCommand, message: "unknown command"))
        let noBody = ControlRequest(session: session.id, token: session.token, command: "notify").encodedLine()
        #expect(await ask(rig, noBody) == .failed(.badRequest, message: "notify needs a message"))
        let long = ControlRequest(
            session: session.id, token: session.token, command: "notify",
            arguments: ["body": .text(String(repeating: "x", count: Wire.maxControlLineBytes))]
        ).encodedLine()
        #expect(await ask(rig, long) == .failed(.badRequest, message: "request too long"))
        #expect(rig.diagnostics.controlAccepted == 0)
        await rig.stop()
    }

    @Test("an app that does not answer gets timeout written for it")
    func timeout() async throws {
        let rig = TestBridge {
            $0.controlPeerValidator = { _, _ in true }
            $0.controlTimeout = .milliseconds(150)
        }
        try await rig.start()
        let session = rig.newSession()
        let silent = Task { for await _ in rig.bridge.controlRequests {} }
        #expect(await ask(rig, request(session)) == .failed(.timeout, message: "Kovan did not answer in time"))
        #expect(await eventually { rig.diagnostics.controlTimedOut == 1 })
        silent.cancel()
        await rig.stop()
    }

    @Test("hook events keep working beside control requests")
    func hooksStillWork() async throws {
        let rig = TestBridge { $0.controlPeerValidator = { _, _ in true } }
        try await rig.start()
        let session = rig.newSession()
        let answering = Task { for await event in rig.bridge.controlRequests { event.responder.respond(.done([:])) } }
        rig.deliver(rig.message(session))
        #expect(await ask(rig, request(session)) == .done([:]))
        #expect(await rig.collector.waitForCount(1))
        answering.cancel()
        await rig.stop()
    }
}
