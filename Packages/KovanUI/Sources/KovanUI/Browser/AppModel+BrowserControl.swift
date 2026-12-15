import Foundation
import KovanCore

/// `kovan browser` (design §11.5, ADR-0029): a process of a session opens, reads and drives the browser
/// tab of that session — never another session's, never a page that is not served from this Mac (the
/// pane itself may show one), never with a script of its own.
extension AppModel {
    /// How often a wait looks at the page.
    static let browserPollInterval: Duration = .milliseconds(150)
    /// How long `open` waits for the page before it answers that it is still loading.
    static let browserOpenWait: Duration = .seconds(8)

    /// Carries out a browser action for the session that asked.
    func performBrowser(_ action: BrowserAction, for runtime: SessionRuntime) async -> ControlOutcome {
        let session = runtime.id
        switch action {
        case .open(let address):
            return await openBrowser(address, for: runtime)
        case .close:
            let wasOpen = browser.pages[session] != nil
            if wasOpen { browser.close(session) }
            return done(action, ["closed": .flag(wasOpen)])
        case .snapshot:
            return await snapshotBrowser(of: session)
        case .click(let ref):
            return await act(action, "click", ["ref": ref], ref: ref, in: session)
        case .fill(let ref, let text, let submit):
            return await act(
                action, "fill", ["ref": ref, "text": text, "submit": submit ? "1" : "0"], ref: ref, in: session)
        case .wait(let condition, let timeout):
            return await waitInBrowser(for: condition, timeout: timeout, in: session)
        }
    }

    // MARK: open

    private func openBrowser(_ address: String?, for runtime: SessionRuntime) async -> ControlOutcome {
        let session = runtime.id
        if let address {
            guard let url = BrowserAddress.parseLoopback(address) else {
                return .failed(
                    .badRequest,
                    message: "only a port or an address on this Mac opens here (3000, localhost:3000): \(address)")
            }
            openInBrowser(url, for: session)
        } else {
            showBrowser(of: session)
        }
        guard let page = browser.pages[session], page.url != nil else {
            return .failed(.noBrowser, message: "no page to show: give a port or an address (kovan browser open 3000)")
        }
        // The pane may show a site the user went to; an agent does not work there (ADR-0029).
        guard browser.hasLocalPage(session) || page.failure != nil else { return notLocal }
        browser.markDriven(session)
        let clock = ContinuousClock()
        let deadline = clock.now + Self.browserOpenWait
        while page.isLoading, page.failure == nil, browser.pages[session] === page, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard browser.pages[session] === page else { return noBrowser }
        switch page.failure {
        case .unreachable(let url):
            return .failed(
                .unavailable,
                message: "nothing answers at \(BrowserAddress.hostLabel(url)); is the server running? try again shortly"
            )
        case .failed(_, let message):
            return .failed(.unavailable, message: "the page could not be loaded: \(message)")
        case nil:
            return done(
                .open(address: address),
                [
                    "url": .text(page.url?.absoluteString ?? ""), "title": .text(page.title),
                    "loaded": .flag(!page.isLoading),
                ])
        }
    }

    // MARK: snapshot, click, fill

    private func snapshotBrowser(of session: SessionID) async -> ControlOutcome {
        if let refusal = refusal(for: session) { return refusal }
        guard let reply = await browser.run("snapshot", in: session), reply.ok, let tree = reply.snapshot else {
            return .failed(.unavailable, message: "the page could not be read; try again when it has loaded")
        }
        let bounded = BrowserStore.bounded(tree)
        return done(
            .snapshot,
            [
                "snapshot": .text(bounded.text), "url": .text(reply.url ?? ""), "title": .text(reply.title ?? ""),
                "truncated": .flag(bounded.wasCut || reply.truncated == true),
            ])
    }

    private func act(
        _ action: BrowserAction, _ name: String, _ arguments: [String: String], ref: String, in session: SessionID
    ) async -> ControlOutcome {
        if let refusal = refusal(for: session) { return refusal }
        guard let reply = await browser.run(name, arguments, in: session) else {
            return .failed(.unavailable, message: "the page could not carry out the action")
        }
        guard reply.ok else {
            let code = reply.code.flatMap(ControlError.init(rawValue:)) ?? .unavailable
            return .failed(code, message: ControlText.clean(reply.message ?? "", limit: ControlText.bodyLimit))
        }
        return done(action, ["ref": .text(ref)])
    }

    // MARK: wait

    private func waitInBrowser(
        for condition: BrowserWaitCondition, timeout: Double, in session: SessionID
    ) async -> ControlOutcome {
        if let refusal = refusal(for: session) { return refusal }
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(Int(min(timeout, BrowserAction.maximumWait) * 1000))
        while true {
            guard let page = browser.pages[session] else { return noBrowser }
            guard browser.hasLocalPage(session) else { return notLocal }
            if await holds(condition, on: page) {
                return done(.wait(condition, timeout: timeout), ["met": .flag(true)])
            }
            guard clock.now < deadline else { break }
            try? await Task.sleep(for: Self.browserPollInterval)
        }
        return .failed(.timeout, message: "the page did not get there within \(timeout.formatted()) s")
    }

    /// Whether a wait's condition holds on the page as it is now.
    private func holds(_ condition: BrowserWaitCondition, on page: BrowserPage) async -> Bool {
        let probe: (kind: String, value: String)
        switch condition {
        case .loaded:
            guard !page.isLoading, page.failure == nil else { return false }
            probe = ("loaded", "")
        case .text(let text): probe = ("text", text)
        case .gone(let text): probe = ("gone", text)
        case .url(let part): probe = ("url", part)
        }
        return await browser.run("probe", ["kind": probe.kind, "value": probe.value], in: page.id)?.met == true
    }

    // MARK: Answers

    /// Why an action cannot work on a session's page: there is none, or it is not served from this Mac.
    private func refusal(for session: SessionID) -> ControlOutcome? {
        guard browser.hasPage(session) else { return noBrowser }
        return browser.hasLocalPage(session) ? nil : notLocal
    }

    private var notLocal: ControlOutcome {
        .failed(
            .unavailable,
            message: "the page in the browser pane is not served from this computer; kovan browser works on "
                + "local pages only (kovan browser open <port>)")
    }

    private var noBrowser: ControlOutcome {
        .failed(.noBrowser, message: "this session's browser has no page: kovan browser open <port>")
    }

    private func done(_ action: BrowserAction, _ values: [String: ControlValue]) -> ControlOutcome {
        var result = values
        result["action"] = .text(action.name)
        return .done(result)
    }
}
