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
            setTimeout(function () { location.href = "https://kovan-test.invalid/away"; }, 100);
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

    @Test("a page that sends itself to another site is stopped: the pane is told, nothing else is loaded")
    func blocksLeaving() async throws {
        let server = try LoopbackPageServer(html: Self.html)
        let port = try await server.start()
        defer { server.stop() }
        let host = BrowserWebHost()
        var events: [BrowserDisplayEvent] = []
        host.onEvent = { events.append($0) }
        let window = window(for: host)
        host.load(try #require(URL(string: "http://127.0.0.1:\(port)/?leave")))

        let away = try #require(URL(string: "https://kovan-test.invalid/away"))
        #expect(await eventually(timeout: .seconds(30)) { events.contains(.blocked(away)) })
        #expect(!events.contains(.openExternally(away)), "a redirect is not a click")
        let last = events.compactMap { event -> BrowserNavigationState? in
            if case .state(let state) = event { state } else { nil }
        }.last
        #expect(last?.url?.host == "127.0.0.1", "the page stayed where it was")
        #expect(!events.contains { if case .failed = $0 { true } else { false } })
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
