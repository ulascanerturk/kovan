import AppKit
import Foundation
import Network
import Testing

@testable import KovanUI

/// Serves one page on a loopback port, whatever is asked for; for the tests of the real web view.
@MainActor
private final class LoopbackPageServer {
    private let listener: NWListener

    init(html: String) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let body = Data(html.utf8)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                let head =
                    "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
                    + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                let response = Data(head.utf8) + body
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }

    /// Starts listening and returns the port.
    func start() async throws -> UInt16 {
        listener.start(queue: .global())
        _ = await eventually(timeout: .seconds(10)) { self.listener.port != nil && self.listener.port?.rawValue != 0 }
        return try #require(listener.port?.rawValue)
    }

    func stop() {
        listener.cancel()
    }
}

/// Loads pages in the real browser surface (a `WKWebView`) from a server on a loopback port.
@Suite("Browser page", .serialized, .timeLimit(.minutes(2)))
@MainActor
struct BrowserPageTests {
    private static let html = """
        <!doctype html><html><head><meta charset="utf-8"><title>Kovan deneme sayfası</title></head>
        <body><h1>Merhaba Kovan</h1><p id="state">bekliyor</p>
        <script>
        if (location.search === "?leave") {
            setTimeout(function () { location.href = "file:///etc/hosts"; }, 100);
        }
        </script></body></html>
        """

    private func window(for host: BrowserWebHost) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        // Closed by the test while Swift still holds it: AppKit must not release it a second time.
        window.isReleasedWhenClosed = false
        window.contentView = host.view
        return window
    }

    @Test("a page of this Mac loads by address and by name: title, history state and text arrive")
    func loads() async throws {
        let server = try LoopbackPageServer(html: Self.html)
        let port = try await server.start()
        defer { server.stop() }

        for name in ["127.0.0.1", "localhost"] {
            let host = BrowserWebHost()
            var events: [BrowserDisplayEvent] = []
            host.onEvent = { events.append($0) }
            let window = window(for: host)
            let address = try #require(URL(string: "http://\(name):\(port)/"))
            host.load(address)

            let loaded = await eventually(timeout: .seconds(30)) {
                events.contains { event in
                    guard case .state(let state) = event else { return false }
                    return state.title == "Kovan deneme sayfası" && !state.isLoading
                }
            }
            #expect(loaded, "the page at \(name) loaded")
            #expect(events.contains(.committed))
            #expect(!events.contains { if case .failed = $0 { true } else { false } })
            let text = await host.text()
            #expect(text?.contains("Merhaba Kovan") == true)
            host.close()
            window.close()
        }
    }

    @Test("a page that sends itself to a file is stopped where it is; the script answers for local pages only")
    func staysOnTheWeb() async throws {
        let server = try LoopbackPageServer(html: Self.html)
        let port = try await server.start()
        defer { server.stop() }
        let host = BrowserWebHost()
        var events: [BrowserDisplayEvent] = []
        host.onEvent = { events.append($0) }
        let window = window(for: host)
        #expect(await host.run("snapshot", arguments: [:]) == BrowserWebHost.notLocalReply, "no page yet")
        host.load(try #require(URL(string: "http://127.0.0.1:\(port)/?leave")))
        #expect(await eventually(timeout: .seconds(30)) { events.contains(.committed) })

        // The page tries to leave for a file after 100 ms; half a second later it is still there.
        try await Task.sleep(for: .milliseconds(600))
        let last = events.compactMap { event -> BrowserNavigationState? in
            if case .state(let state) = event { state } else { nil }
        }.last
        #expect(last?.url?.host == "127.0.0.1" && last?.url?.scheme == "http")
        #expect(!events.contains { if case .failed = $0 { true } else { false } })

        // The script runs for the host Kovan checked, and only for it.
        let fine = try #require(await host.run("probe", arguments: ["kind": "url", "value": "127.0.0.1"]))
        #expect(try JSONDecoder().decode(BrowserScriptReply.self, from: Data(fine.utf8)).met == true)
        let other = try #require(
            await host.evaluate("snapshot", payload: ["expectedHost": "example.com", "expectedPort": ""]))
        let refused = try JSONDecoder().decode(BrowserScriptReply.self, from: Data(other.utf8))
        #expect(!refused.ok && refused.code == "unavailable" && refused.snapshot == nil)
        #expect(BrowserWebHost.explicitPort(of: try #require(URL(string: "http://localhost:80/"))) == "")
        #expect(BrowserWebHost.explicitPort(of: try #require(URL(string: "https://localhost:8443/"))) == "8443")
        host.close()
        window.close()
    }

    private static let form = """
        <!doctype html><html><head><meta charset="utf-8"><title>Giriş</title>
        <style>.card { cursor: pointer } .gizli { display: none }</style></head>
        <body><h1>Giriş</h1>
        <form id="f" onsubmit="event.preventDefault(); gonder()">
          <label for="mail">E-posta</label><input id="mail" type="email">
          <label>Parola <input id="pw" type="password" value="çok-gizli-parola"></label>
          <label for="plan">Plan</label>
          <select id="plan"><option value="free">Ücretsiz</option><option value="pro">Profesyonel</option></select>
          <label><input id="ok" type="checkbox"> Koşulları kabul ediyorum</label>
          <button type="submit">Giriş yap</button>
        </form>
        <p>Hesabın yok mu? <a href="/kayit">Kayıt <b>ol</b></a></p>
        <div class="card" id="kart">Kart
          <button type="button" id="ic" onclick="event.stopPropagation(); ic()">İç düğme</button></div>
        <p id="dunya"></p>
        <div class="gizli">görünmez metin</div>
        <button disabled>Kapalı</button>
        <p id="sonuc"></p>
        <script>
        var yazilan = "";
        document.getElementById("mail").addEventListener("input", function (e) { yazilan = e.target.value; });
        function gonder() {
            var plan = document.getElementById("plan").value;
            var kabul = document.getElementById("ok").checked ? "evet" : "hayır";
            setTimeout(function () {
                document.getElementById("sonuc").textContent = "Hoş geldin " + yazilan + " / " + plan + " / " + kabul;
            }, 150);
        }
        function ic() { document.getElementById("sonuc").textContent = "iç düğme"; }
        // The page keeps saying whether it can see the automation script's world.
        setInterval(function () {
            var sees = typeof kovanAutomation !== "undefined" || typeof __kovan !== "undefined";
            document.getElementById("dunya").textContent = sees ? "sayfa betiği görüyor" : "sayfa betiği görmüyor";
        }, 50);
        </script></body></html>
        """

    private func reply(_ host: BrowserWebHost, _ action: String, _ arguments: [String: String] = [:]) async throws
        -> BrowserScriptReply
    {
        let json = try #require(await host.run(action, arguments: arguments))
        return try JSONDecoder().decode(BrowserScriptReply.self, from: Data(json.utf8))
    }

    /// The reference a snapshot gave the node whose line contains `text`.
    private func ref(of text: String, in snapshot: String) throws -> String {
        let line = try #require(snapshot.split(separator: "\n").first { $0.contains(text) })
        let match = try #require(line.firstMatch(of: /\[ref=(e\d+)\]/))
        return String(match.1)
    }

    /// The form page, loaded in a real web view.
    private func loadedForm() async throws -> (server: LoopbackPageServer, host: BrowserWebHost, window: NSWindow) {
        let server = try LoopbackPageServer(html: Self.form)
        let port = try await server.start()
        let host = BrowserWebHost()
        var events: [BrowserDisplayEvent] = []
        host.onEvent = { events.append($0) }
        let window = window(for: host)
        host.load(try #require(URL(string: "http://127.0.0.1:\(port)/")))
        #expect(await eventually(timeout: .seconds(30)) { events.contains(.committed) })
        #expect(try await probes(host, ["kind": "loaded"]))
        return (server, host, window)
    }

    /// Asks the page until a condition holds, for a few seconds.
    private func probes(_ host: BrowserWebHost, _ arguments: [String: String]) async throws -> Bool {
        for _ in 0..<200 {
            if (try? await reply(host, "probe", arguments))?.met == true { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    @Test("the automation script reads a form as a tree, fills and submits it, and never reads a password")
    func automation() async throws {
        let (server, host, window) = try await loadedForm()
        defer { server.stop() }

        let first = try await reply(host, "snapshot")
        let tree = try #require(first.snapshot)
        #expect(first.ok && first.title == "Giriş" && first.truncated == false)
        #expect(tree.contains(#"- heading "Giriş" [level=1]"#))
        #expect(tree.contains(#"- textbox "E-posta" [ref="#))
        #expect(tree.contains(#"textbox "Parola" [ref="#) && tree.contains("[password]"))
        #expect(!tree.contains("çok-gizli-parola"), "a password's value is never read")
        #expect(tree.contains(#"combobox "Plan""#) && tree.contains(#"options=["Ücretsiz" "Profesyonel"]"#))
        #expect(tree.contains(#"checkbox "Koşulları kabul ediyorum" [ref="#))
        #expect(tree.contains(#"- button "Giriş yap" [ref="#))
        #expect(tree.contains(#"link "Kayıt ol" [ref="#) && tree.contains("→ /kayit"))
        #expect(
            tree.contains("clickable [ref=") && tree.contains(#"button "İç düğme" [ref="#),
            "a card and the button in it")
        #expect(tree.contains(#"button "Kapalı" [ref="#) && tree.contains("[disabled]"))
        #expect(!tree.contains("görünmez metin"), "hidden content is left out")
        #expect(!tree.contains(#"text "E-posta""#), "a label is not repeated as text")

        // Fill, choose, check, submit.
        let mail = try ref(of: #"textbox "E-posta""#, in: tree)
        #expect(try await reply(host, "fill", ["ref": mail, "text": "ada@ornek.dev", "submit": "0"]).ok)
        #expect(try await reply(host, "fill", ["ref": try ref(of: "combobox", in: tree), "text": "Profesyonel"]).ok)
        #expect(try await reply(host, "click", ["ref": try ref(of: "checkbox", in: tree)]).ok)
        #expect(try await reply(host, "click", ["ref": try ref(of: #"button "Giriş yap""#, in: tree)]).ok)
        #expect(
            try await probes(host, ["kind": "text", "value": "Hoş geldin ada@ornek.dev / pro / evet"]),
            "the page heard the input, the choice and the click")

        // The next snapshot shows the new state.
        let second = try await reply(host, "snapshot")
        #expect(second.snapshot?.contains("[checked]") == true)
        #expect(second.snapshot?.contains(#"value="Profesyonel""#) == true)
        #expect(second.snapshot?.contains(#"value="ada@ornek.dev""#) == true)
        let pageText = await host.text()
        #expect(pageText?.contains("Hoş geldin") == true)
        host.close()
        window.close()
    }

    @Test("what the page refuses comes back with its reason; a text is never code; the page cannot see the script")
    func automationLimits() async throws {
        let (server, host, window) = try await loadedForm()
        defer { server.stop() }
        let tree = try #require(try await reply(host, "snapshot").snapshot)

        let disabled = try await reply(host, "click", ["ref": try ref(of: #"button "Kapalı""#, in: tree)])
        #expect(!disabled.ok && disabled.code == "unavailable")
        let checkbox = try await reply(host, "fill", ["ref": try ref(of: "checkbox", in: tree), "text": "x"])
        #expect(!checkbox.ok && checkbox.code == "badRequest")
        let unknown = try await reply(host, "click", ["ref": "e999"])
        #expect(!unknown.ok && unknown.code == "noSuchElement")
        let option = try await reply(host, "fill", ["ref": try ref(of: "combobox", in: tree), "text": "Kurumsal"])
        #expect(!option.ok && option.code == "badRequest")

        // A text is a value, never code. It is no e-mail address either: the form says why it is not sent.
        let mail = try ref(of: #"textbox "E-posta""#, in: tree)
        let hostile = "\"); document.title = 'ele geçirildi'; (\""
        let invalid = try await reply(host, "fill", ["ref": mail, "text": hostile, "submit": "1"])
        #expect(!invalid.ok && invalid.code == "unavailable")
        let second = try await reply(host, "snapshot")
        #expect(second.title == "Giriş")
        #expect(second.snapshot?.contains("ele geçirildi") == true, "the text went into the field as written")

        // The script ran several times by now; the page's own scripts still do not see its world.
        #expect(try await probes(host, ["kind": "text", "value": "sayfa betiği görmüyor"]))
        #expect(try await reply(host, "probe", ["kind": "text", "value": "sayfa betiği görüyor"]).met == false)
        host.close()
        window.close()
    }

    @Test("an address nobody listens on is reported as unreachable")
    func unreachable() async throws {
        // A port that was just in use and is closed again.
        let server = try LoopbackPageServer(html: Self.html)
        let port = try await server.start()
        server.stop()
        try await Task.sleep(for: .milliseconds(200))

        let host = BrowserWebHost()
        var events: [BrowserDisplayEvent] = []
        host.onEvent = { events.append($0) }
        let window = window(for: host)
        let address = try #require(URL(string: "http://127.0.0.1:\(port)/"))
        host.load(address)

        let failed = await eventually(timeout: .seconds(30)) {
            events.contains { if case .failed(.unreachable) = $0 { true } else { false } }
        }
        #expect(failed)
        host.close()
        window.close()
    }
}
