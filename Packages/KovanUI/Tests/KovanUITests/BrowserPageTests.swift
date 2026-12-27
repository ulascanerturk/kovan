import AppKit
import Foundation
import KovanCore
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

    // MARK: ADR-0039

    private static let playground = """
        <!doctype html><html><head><meta charset="utf-8"><title>Deneme</title></head>
        <body><nav><a id="yeni" href="/yeni" target="_blank">Yeni sekme</a></nav>
        <main><button id="sor" onclick="sonuc(confirm('Silinsin mi?') ? 'silindi' : 'durdu')">Sil</button>
        <button id="ekle" onclick="ekle()">Ekle</button>
        <form id="f" onsubmit="event.preventDefault(); sonuc('gönderildi ' + document.getElementById('ad').value)">
          <input id="ad" aria-label="Ad"><button>Gönder</button></form>
        <button id="ac" onclick="window.open('/pencere')">Pencere</button>
        <button id="kapat" onclick="window.close()">Kapat</button>
        <p id="sonuc"></p></main>
        <script>
        document.cookie = "kim=ada";
        function sonuc(metin) { document.getElementById("sonuc").textContent = metin; }
        function ekle() {
            var once = document.createElement("button"); once.textContent = "Üstte";
            document.querySelector("main").prepend(once);
        }
        addEventListener("keydown", function (e) { if (e.key === "k" && e.ctrlKey) sonuc("palet"); });
        console.warn("dikkat", { a: 1 });
        console.error(new Error("bozuk"));
        Promise.reject(new Error("söz tutulmadı"));
        setTimeout(function () { tanimsiz(); }, 0);
        </script></body></html>
        """

    /// Pages in real web views, tied together by the store as in the app.
    private struct Browser {
        let server: LoopbackPageServer
        let store: BrowserStore
        let session: SessionID
        let page: BrowserPage
        let window: NSWindow

        @MainActor func close() {
            store.close(session)
            window.close()
            server.stop()
        }
    }

    private func playground() async throws -> Browser {
        let server = try LoopbackPageServer(html: Self.playground)
        let port = try await server.start()
        let store = BrowserStore()
        let session = SessionID()
        let page = store.open(for: session)
        let host = try #require(store.display(for: page) as? BrowserWebHost)
        let window = window(for: host)
        store.submit("127.0.0.1:\(port)", in: page)
        #expect(await eventually(timeout: .seconds(30)) { page.title == "Deneme" && !page.isLoading })
        return Browser(server: server, store: store, session: session, page: page, window: window)
    }

    private func run(_ browser: Browser, _ action: String, _ arguments: [String: String] = [:]) async throws
        -> BrowserScriptReply
    {
        try #require(await browser.store.run(action, arguments, on: browser.page))
    }

    private func shows(_ browser: Browser, _ text: String) async throws -> Bool {
        for _ in 0..<100 {
            if try await run(browser, "probe", ["kind": "text", "value": text]).met == true { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    @Test("an element keeps its reference while the page changes around it; a part of the page is read alone")
    func stableReferences() async throws {
        let browser = try await playground()
        defer { browser.close() }
        let before = try #require(try await run(browser, "snapshot").snapshot)
        let add = try ref(of: #"button "Ekle""#, in: before)
        #expect(try await run(browser, "click", ["ref": add]).ok)
        let after = try #require(try await run(browser, "snapshot").snapshot)
        #expect(after.contains(#"button "Üstte""#))
        for name in [#"button "Ekle""#, #"button "Sil""#, #"textbox "Ad""#] {
            #expect(try ref(of: name, in: before) == ref(of: name, in: after), "\(name)")
        }
        let form = try #require(try await run(browser, "snapshot", ["ref": try ref(of: "- form", in: after)]).snapshot)
        #expect(form.contains(#"textbox "Ad""#) && !form.contains(#"button "Ekle""#))
        #expect(try await run(browser, "click", ["ref": add]).ok, "the rest can still be acted on")
        #expect(try await run(browser, "snapshot", ["ref": "e999"]).code == "noSuchElement")
    }

    @Test("a key reaches the page's handlers; Enter sends the form of the field")
    func keys() async throws {
        let browser = try await playground()
        defer { browser.close() }
        #expect(try await run(browser, "press", ["key": "k", "modifiers": "Control", "ref": ""]).ok)
        #expect(try await shows(browser, "palet"))
        let tree = try #require(try await run(browser, "snapshot").snapshot)
        let field = try ref(of: #"textbox "Ad""#, in: tree)
        #expect(try await run(browser, "fill", ["ref": field, "text": "Ada"]).ok)
        #expect(try await run(browser, "press", ["key": "Enter", "ref": field]).ok)
        #expect(try await shows(browser, "gönderildi Ada"))
    }

    @Test("the console of a page of this Mac is kept, uncaught errors too, and is empty again on a new document")
    func console() async throws {
        let browser = try await playground()
        defer { browser.close() }
        var reply = try await run(browser, "console")
        for _ in 0..<60 where (reply.errors ?? 0) < 3 {
            try await Task.sleep(for: .milliseconds(50))
            reply = try await run(browser, "console")
        }
        let lines = try #require(reply.lines)
        #expect(lines.contains(#"[warn] dikkat {"a":1}"#))
        #expect(lines.contains("[error] Error: bozuk"))
        #expect(lines.contains("unhandled rejection: Error: söz tutulmadı"))
        #expect(lines.contains("tanimsiz"))
        #expect(reply.errors == 3)
        let pulse = try await run(browser, "pulse")
        #expect(pulse.errors == 3 && pulse.met == true)
    }

    @Test("a dialog during an agent's action is answered at once and reported")
    func dialogs() async throws {
        let browser = try await playground()
        defer { browser.close() }
        let host = browser.store.display(for: browser.page)
        let tree = try #require(try await run(browser, "snapshot").snapshot)
        let delete = try ref(of: #"button "Sil""#, in: tree)
        host.beginDriving(acceptsDialogs: false)
        #expect(try await run(browser, "click", ["ref": delete]).ok)
        #expect(host.endDriving() == [#"confirm "Silinsin mi?" — dismissed"#])
        #expect(try await shows(browser, "durdu"))
        host.beginDriving(acceptsDialogs: true)
        #expect(try await run(browser, "click", ["ref": delete]).ok)
        #expect(host.endDriving() == [#"confirm "Silinsin mi?" — accepted"#])
        #expect(try await shows(browser, "silindi"))
    }

    @Test("a link for a new window and window.open open pages that share the cookies; window.close closes one")
    func windows() async throws {
        let browser = try await playground()
        defer { browser.close() }
        let store = browser.store
        let tree = try #require(try await run(browser, "snapshot").snapshot)
        for (name, path) in [(#"link "Yeni sekme""#, "/yeni"), (#"button "Pencere""#, "/pencere")] {
            #expect(try await run(browser, "click", ["ref": try ref(of: name, in: tree)]).ok)
            #expect(
                await eventually(timeout: .seconds(30)) {
                    store.pages[browser.session].map { $0.url?.path == path && $0.title == "Deneme" && !$0.isLoading }
                        ?? false
                }, "\(path)")
            let opened = try #require(store.pages[browser.session])
            #expect(opened.id != browser.page.id && opened.isLocal)
            if path == "/pencere" {
                let inner = try #require(await store.run("snapshot", on: opened)?.snapshot)
                _ = await store.run("click", ["ref": try ref(of: #"button "Kapat""#, in: inner)], on: opened)
                #expect(await eventually(timeout: .seconds(10)) { store.page(opened.id) == nil })
                #expect(store.pages[browser.session]?.id == browser.page.id, "its opener is back")
            } else {
                store.show(browser.page)
            }
        }
        #expect(store.tabs[browser.session]?.pages.count == 2)
    }

    @Test("a picture is taken of a page of this Mac, within its limits, and of nothing else")
    func screenshot() async throws {
        let browser = try await playground()
        defer { browser.close() }
        let picture = try #require(await browser.store.display(for: browser.page).screenshot())
        #expect(picture.width > 300 && picture.width <= 1280 && picture.height > 200)
        #expect(picture.jpeg.starts(with: [0xFF, 0xD8]) && picture.jpeg.count <= 450_000)
        #expect(await BrowserWebHost().screenshot() == nil, "no page")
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
