import Darwin
import Foundation
import KovanCore
import KovanIPC
import Testing

@testable import KovanCLI

@Suite("kovan command line")
struct InvocationTests {
    private func parse(_ arguments: [String]) throws(UsageError) -> Invocation {
        try InvocationParser.parse(arguments, currentDirectory: "/tmp/proje")
    }

    @Test("new: options, a relative directory against the current one, the current one by default")
    func new() throws {
        #expect(
            try parse(["new"])
                == .request(command: "new", arguments: ["cwd": .text("/tmp/proje")], json: false))
        #expect(
            try parse([
                "new", "--profile", "Şirket", "--model=opus", "--split", "right", "--cwd", "../x", "--background",
                "--json",
            ])
                == .request(
                    command: "new",
                    arguments: [
                        "profile": .text("Şirket"), "model": .text("opus"), "split": .text("right"),
                        "cwd": .text("/tmp/x"), "background": .flag(true),
                    ], json: true))
    }

    @Test("notify joins its words; purpose takes one known value; status takes none")
    func others() throws {
        #expect(
            try parse(["notify", "derleme", "bitti", "--title", "CI"])
                == .request(
                    command: "notify", arguments: ["body": .text("derleme bitti"), "title": .text("CI")], json: false))
        #expect(
            try parse(["notify", "--", "--not-an-option"])
                == .request(command: "notify", arguments: ["body": .text("--not-an-option")], json: false))
        #expect(
            try parse(["purpose", "auto"])
                == .request(command: "purpose", arguments: ["purpose": .text("auto")], json: false))
        #expect(try parse(["status", "--json"]) == .request(command: "status", arguments: [:], json: true))
        #expect(try parse([]) == .help(nil))
        #expect(try parse(["help", "new"]) == .help("new"))
        #expect(try parse(["--version"]) == .version)
    }

    @Test("browser: an action with its words and options (ADR-0029)")
    func browser() throws {
        func fields(_ arguments: [String]) throws -> [String: ControlValue] {
            guard case .request("browser", let fields, _) = try parse(["browser"] + arguments) else { return [:] }
            return fields
        }
        #expect(try fields(["open"]) == ["action": .text("open")])
        #expect(try fields(["open", "3000"]) == ["action": .text("open"), "address": .text("3000")])
        #expect(try fields(["snapshot"]) == ["action": .text("snapshot")])
        #expect(try fields(["click", "e12"]) == ["action": .text("click"), "ref": .text("e12")])
        #expect(
            try fields(["fill", "e3", "merhaba", "dünya", "--submit"])
                == ["action": .text("fill"), "ref": .text("e3"), "text": .text("merhaba dünya"), "submit": .flag(true)])
        #expect(
            try fields(["fill", "e3", "--", "--not-an-option"])
                == ["action": .text("fill"), "ref": .text("e3"), "text": .text("--not-an-option")])
        #expect(
            try fields(["wait", "--text", "Hoş geldin", "--timeout", "3"])
                == ["action": .text("wait"), "text": .text("Hoş geldin"), "timeout": .text("3.0")])
        #expect(try fields(["wait"]) == ["action": .text("wait")])
        #expect(try fields(["close"]) == ["action": .text("close")])
        #expect(
            try parse(["browser", "snapshot", "--json"])
                == .request(
                    command: "browser", arguments: ["action": .text("snapshot")], json: true))
        for bad in [
            [], ["eval", "1+1"], ["open", "3000", "4000"], ["snapshot", "now"], ["click"], ["click", "button"],
            ["click", "e1", "--submit"], ["fill", "e1"], ["fill", "x", "text"], ["wait", "--text", "a", "--gone", "b"],
            ["wait", "--timeout", "soon"], ["open", "--text", "a"],
        ] {
            #expect(throws: UsageError.self, "\(bad)") { try parse(["browser"] + bad) }
        }
    }

    @Test("skill prints a text without a session; an unknown skill is a usage error")
    func skill() throws {
        #expect(try parse(["skill"]) == .skill(nil))
        #expect(try parse(["skill", "browser"]) == .skill("browser"))
        #expect(throws: UsageError.self) { try parse(["skill", "tarayici"]) }
        var printed: [String] = []
        let status = KovanCommand.run(
            arguments: ["skill", "browser"], environment: [:], currentDirectory: "/tmp",
            output: { printed.append($0) }, errors: { _ in })
        #expect(status == KovanCommand.Status.ok)
        #expect(printed.first?.hasPrefix("---\nname: kovan-browser") == true)
        #expect(printed.first?.contains("kovan browser snapshot") == true)
    }

    @Test("browser: tabs, keys, options and a picture (ADR-0039)")
    func browserPages() throws {
        func fields(_ arguments: String...) throws -> [String: ControlValue] {
            guard case .request("browser", let fields, _) = try parse(["browser"] + arguments) else { return [:] }
            return fields
        }
        #expect(
            try fields("open", "3000", "--new", "--snapshot") == [
                "action": .text("open"), "address": .text("3000"), "newTab": .flag(true), "snapshot": .flag(true),
            ])
        #expect(
            try fields("click", "e3", "--accept") == [
                "action": .text("click"), "ref": .text("e3"), "accept": .flag(true),
            ])
        #expect(
            try fields("press", "Control+k", "e2") == [
                "action": .text("press"), "key": .text("Control+k"), "ref": .text("e2"),
            ])
        #expect(try fields("snapshot", "e7") == ["action": .text("snapshot"), "ref": .text("e7")])
        #expect(try fields("close", "t2") == ["action": .text("close"), "tab": .text("t2")])
        #expect(try fields("tabs") == ["action": .text("tabs")])
        for bad in [
            ["tab"], ["tab", "2"], ["press"], ["press", "Launch"], ["console", "--snapshot"], ["wait", "--accept"],
            ["click", "e1", "--new"], ["screenshot"], ["screenshot", "a.png"], ["reload", "now"],
        ] {
            #expect(throws: UsageError.self, "\(bad)") { try parse(["browser"] + bad) }
        }
    }

    @Test("a screenshot is written by the caller's process; the answer names the file, not the picture")
    func screenshot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-cli-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let environment = [
            "KOVAN_SESSION_ID": UUID().uuidString, "KOVAN_TOKEN": "t", "KOVAN_SOCKET": "/tmp/kovan-test.sock",
        ]
        var printed: [String] = []
        func take(_ name: String, _ answer: ControlOutcome) -> Int32 {
            KovanCommand.run(
                arguments: ["browser", "screenshot", name, "--json"], environment: environment,
                currentDirectory: directory.path, output: { printed.append($0) }, errors: { printed.append($0) },
                send: { _, _ in answer })
        }
        let answer = ControlOutcome.done([
            "action": .text("screenshot"), "image": .text("AQID"), "width": .text("2"), "height": .text("1"),
        ])
        #expect(take("sayfa.jpg", answer) == 0)
        #expect(try Data(contentsOf: directory.appendingPathComponent("sayfa.jpg")) == Data([1, 2, 3]))
        #expect(printed.last?.contains("sayfa.jpg") == true && printed.last?.contains("AQID") == false)
        #expect(take("yok/sayfa.jpg", answer) == 1)
        #expect(take("bos.jpg", .failed(.noBrowser, message: "none")) == 1)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("bos.jpg").path))
    }

    @Test("what came of an action is told in lines, the page last")
    func actionSummary() {
        #expect(
            KovanCommand.browserSummary([
                "action": .text("click"), "ref": .text("e1"), "dialog": .text("confirm \"Sil?\" — dismissed"),
                "opened": .text("t2"), "errors": .text("1 (kovan browser console)"), "snapshot": .text("- text \"x\""),
            ]) == """
                clicked e1
                the page asked: confirm "Sil?" — dismissed
                a new tab opened and is the current one: t2
                new errors in the page's console: 1 (kovan browser console)
                - text "x"
                """)
        #expect(
            KovanCommand.browserSummary(["action": .text("console"), "console": .text("")]) == "the console is empty")
    }

    @Test("a snapshot is printed as the page tree; the other browser answers in a word")
    func browserSummaries() {
        let snapshot = KovanCommand.browserSummary([
            "action": .text("snapshot"), "snapshot": .text("- button \"Kaydet\" [ref=e1]"), "title": .text("Ayarlar"),
            "url": .text("http://localhost:3000/"), "truncated": .flag(true),
        ])
        #expect(
            snapshot
                == "# Ayarlar — http://localhost:3000/\n- button \"Kaydet\" [ref=e1]\n# cut: the page has more than fits; "
                + "read one part with a snapshot of its reference"
        )
        #expect(KovanCommand.browserSummary(["action": .text("click"), "ref": .text("e1")]) == "clicked e1")
        #expect(
            KovanCommand.browserSummary(["action": .text("close"), "closed": .flag(false)]) == "no browser was open")
        #expect(
            KovanCommand.browserSummary([
                "action": .text("open"), "url": .text("http://localhost:3000/"), "loaded": .flag(false),
            ])
                == "opened http://localhost:3000/ (still loading; kovan browser wait)")
    }

    @Test("what does not make sense is a usage error")
    func usage() {
        for arguments in [
            ["frobnicate"], ["new", "--model", "opus"], ["new", "--split", "left"], ["new", "--profile"],
            ["new", "extra"], ["new", "--colour", "red"], ["notify"], ["notify", "  "], ["purpose"],
            ["purpose", "lunch"], ["purpose", "test", "code"], ["status", "now"],
        ] {
            #expect(throws: UsageError.self, "\(arguments)") { try parse(arguments) }
        }
    }
}

@Suite("kovan program")
struct KovanCommandTests {
    private let environment = [
        "KOVAN_SESSION_ID": "7E0C1D2A-0000-4000-8000-000000000001", "KOVAN_TOKEN": "token",
        "KOVAN_SOCKET": "/tmp/kovan-tests/kovan.sock",
    ]

    private struct Run {
        var status: Int32
        var output: [String]
        var errors: [String]
        var sent: ControlRequest?
    }

    private func run(
        _ arguments: [String], environment: [String: String]? = nil,
        answer: Result<ControlOutcome, ClientError> = .success(.done([:]))
    ) -> Run {
        var output: [String] = []
        var errors: [String] = []
        var sent: ControlRequest?
        let status = KovanCommand.run(
            arguments: arguments, environment: environment ?? self.environment, currentDirectory: "/tmp",
            output: { output.append($0) }, errors: { errors.append($0) },
            send: { request, _ throws(ClientError) in
                sent = request
                return try answer.get()
            })
        return Run(status: status, output: output, errors: errors, sent: sent)
    }

    @Test("the request carries the session and token from the environment")
    func request() {
        let result = run(["purpose", "test"], answer: .success(.done(["purpose": .text("test")])))
        #expect(result.status == 0)
        #expect(result.sent?.session.raw.uuidString == "7E0C1D2A-0000-4000-8000-000000000001")
        #expect(result.sent?.token == "token")
        #expect(result.sent?.command == "purpose")
        #expect(result.output == ["purpose: test"])
    }

    @Test("exit statuses: refused 1, usage 2, no session or no answer 3")
    func statuses() {
        let refused = run(
            ["new", "--profile", "x"], answer: .success(.failed(.noSuchProfile, message: "no profile x")))
        #expect(refused.status == 1)
        #expect(refused.errors == ["kovan: no profile x (noSuchProfile)"])
        #expect(run(["purpose"]).status == 2)
        let outside = run(["status"], environment: [:])
        #expect(outside.status == 3)
        #expect(outside.sent == nil)
        #expect(run(["status"], answer: .failure(.cannotConnect)).status == 3)
    }

    @Test("a sandbox that blocks the socket is told apart: status 4 and what to do about it")
    func blockedBySandbox() {
        #expect(ControlClient.connectFailure(errno: EPERM) == .blockedBySandbox)
        #expect(ControlClient.connectFailure(errno: EACCES) == .blockedBySandbox)
        #expect(ControlClient.connectFailure(errno: ENOENT) == .cannotConnect)
        #expect(ControlClient.connectFailure(errno: ECONNREFUSED) == .cannotConnect)

        let blocked = run(["browser", "open", "3000"], answer: .failure(.blockedBySandbox))
        #expect(blocked.status == 4)
        #expect(blocked.errors.count == 1)
        #expect(blocked.errors.first?.contains("sandbox") == true)
        #expect(blocked.errors.first?.contains("outside the sandbox") == true)
        #expect(Skills.browser.contains("status 4"))
    }

    @Test("--json prints the answer as one line, errors included")
    func json() throws {
        let result = run(["status", "--json"], answer: .success(.failed(.rateLimited, message: "slow down")))
        #expect(result.status == 1)
        #expect(result.errors.isEmpty)
        let line = try #require(result.output.first)
        #expect(ControlResult.decode(line: Data(line.utf8)) == .failed(.rateLimited, message: "slow down"))
    }
}

/// Runs blocking work (the client's socket I/O) on its own thread and awaits the result, so it never holds
/// a cooperative thread the bridge's answering task needs (few-core CI runners;
/// `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1` reproduces it).
private func offPool<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        Thread { continuation.resume(returning: work()) }.start()
    }
}

@Suite("kovan against a bridge", .timeLimit(.minutes(1)))
struct ControlClientTests {
    @Test("a request reaches the bridge as a command of the session and the answer comes back")
    func roundTrip() async throws {
        let directory = URL(fileURLWithPath: "/tmp/kovan-cli-\(UUID().uuidString.prefix(8))")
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
                #expect(request.command == .notify(title: nil, body: "bitti"))
                request.responder.respond(.done(["shown": .flag(true)]))
            }
        }
        let request = ControlRequest(
            session: session, token: "secret", command: "notify", arguments: ["body": .text("bitti")])
        let path = socket.path
        let outcome = try await offPool { Result { try ControlClient.send(request, socketPath: path) } }.get()
        #expect(outcome == .done(["shown": .flag(true)]))

        let wrong = ControlRequest(session: session, token: "guess", command: "status")
        let refused = try await offPool { Result { try ControlClient.send(wrong, socketPath: path) } }.get()
        #expect(refused == .failed(.unauthorized, message: "not a Kovan session"))
        await bridge.stop()
        answering.cancel()

        #expect(throws: ClientError.cannotConnect) { try ControlClient.send(request, socketPath: socket.path) }
    }
}
