import Foundation
import KovanCore

/// `kovan browser` (design §11.5, ADR-0029, ADR-0039): a process of a session opens, reads and drives a page
/// of that session's browser — never another session's, never a page that is not served from this Mac (the
/// browser itself may show one), never with a script of its own.
extension AppModel {
    /// How often a wait looks at the page.
    static let browserPollInterval: Duration = .milliseconds(150)
    /// How long `open` waits for the page before it answers that it is still loading.
    static let browserOpenWait: Duration = .seconds(8)

    /// Carries out a browser action for the session that asked.
    func performBrowser(_ action: BrowserAction, _ options: BrowserOptions, for runtime: SessionRuntime) async
        -> ControlOutcome
    {
        let session = runtime.id
        switch action {
        case .open(let address, let newTab):
            return await openBrowser(address, newTab: newTab, options, for: runtime)
        case .tabs:
            return done(action, ["tabs": .text(tabList(of: session))])
        case .selectTab(let name):
            return await selectTab(name, options, in: session)
        case .close(let name):
            return closeTab(name, in: session)
        case .wait(let condition, let timeout):
            return await waitInBrowser(for: condition, timeout: timeout, options, in: session)
        case .snapshot, .click, .fill, .press, .reload, .back, .console, .screenshot:
            // These work on the page the agent is on.
            guard let page = browser.agentPage(of: session), page.hasContent else { return noBrowser }
            guard page.isLocal else { return notLocal }
            browser.setAgentPage(page)
            return await perform(action, options, on: page)
        }
    }

    private func perform(_ action: BrowserAction, _ options: BrowserOptions, on page: BrowserPage) async
        -> ControlOutcome
    {
        switch action {
        case .reload, .back: return await travel(action, options, on: page)
        case .console: return await console(of: page)
        case .screenshot: return await screenshot(of: page)
        case .snapshot(let ref): return await snapshot(action, of: page, ref: ref)
        default:
            guard let step = PageStep(action) else {
                return .failed(.badRequest, message: "unknown browser action")
            }
            return await act(action, step, options, on: page)
        }
    }

    /// An action the page's script carries out: its texts, and what the answer repeats of them.
    private struct PageStep {
        let arguments: [String: String]
        let echo: [String: ControlValue]

        /// Nil for an action that is not the script's.
        init?(_ action: BrowserAction) {
            switch action {
            case .click(let ref):
                arguments = ["ref": ref]
                echo = ["ref": .text(ref)]
            case .fill(let ref, let text, let submit):
                arguments = ["ref": ref, "text": text, "submit": submit ? "1" : "0"]
                echo = ["ref": .text(ref)]
            case .press(let key, let ref):
                let modifiers = key.modifiers.sorted()
                arguments = ["key": key.key, "modifiers": modifiers.joined(separator: "+"), "ref": ref ?? ""]
                let name = key.key == " " ? "Space" : key.key
                echo = ["key": .text((modifiers + [name]).joined(separator: "+"))]
            default:
                return nil
            }
        }
    }

    // MARK: open, reload, back

    private func openBrowser(
        _ address: String?, newTab: Bool, _ options: BrowserOptions, for runtime: SessionRuntime
    ) async -> ControlOutcome {
        let session = runtime.id
        let action = BrowserAction.open(address: address, newTab: newTab)
        if let address {
            guard let url = BrowserAddress.parseLoopback(address) else {
                return .failed(
                    .badRequest,
                    message: "only a port or an address on this Mac opens here (3000, localhost:3000): \(address)")
            }
            guard let page = pageToOpen(in: session, newTab: newTab) else {
                return .failed(
                    .unavailable,
                    message: "\(BrowserStore.maxPages) tabs are open; close one first (kovan browser tabs)")
            }
            browser.load(url, in: page)
            browser.setAgentPage(page)
            browser.show(page)
        }
        showBrowser(of: session)
        guard let page = browser.agentPage(of: session), page.url != nil else {
            return .failed(.noBrowser, message: "no page to show: give a port or an address (kovan browser open 3000)")
        }
        // The browser may show a site the user went to; an agent does not work there (ADR-0029).
        guard page.isLocal || page.failure != nil else { return notLocal }
        browser.setAgentPage(page)
        browser.show(page)
        browser.markDriven(page)
        return await arrival(action, options, on: page)
    }

    /// The page an address is opened in: the agent's own, unless it asked for another one or the user went to
    /// a site outside this Mac there — that page is left alone. Nil when there is no room for a new one.
    private func pageToOpen(in session: SessionID, newTab: Bool) -> BrowserPage? {
        let page = browser.agentPage(of: session) ?? browser.open(for: session)
        let isFree = page.url == nil
        if isFree || (!newTab && (page.isLocal || page.failure != nil)) { return page }
        return browser.newPage(in: session, showing: false)
    }

    private func travel(_ action: BrowserAction, _ options: BrowserOptions, on page: BrowserPage) async
        -> ControlOutcome
    {
        browser.markDriven(page)
        if action == .back {
            guard page.canGoBack else { return .failed(.unavailable, message: "there is no page before this one") }
            browser.goBack(page)
        } else {
            browser.reload(page)
        }
        // The web view says that it loads a moment after it was asked.
        try? await Task.sleep(for: .milliseconds(80))
        return await arrival(action, options, on: page)
    }

    /// Waits until a page that is being loaded is there and says what arrived.
    private func arrival(_ action: BrowserAction, _ options: BrowserOptions, on page: BrowserPage) async
        -> ControlOutcome
    {
        let clock = ContinuousClock()
        let deadline = clock.now + Self.browserOpenWait
        while page.isLoading, page.failure == nil, browser.page(page.id) != nil, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard browser.page(page.id) != nil else { return noBrowser }
        switch page.failure {
        case .unreachable(let url):
            return .failed(
                .unavailable,
                message: "nothing answers at \(BrowserAddress.hostLabel(url)); is the server running? try again shortly"
            )
        case .failed(_, let message):
            return .failed(.unavailable, message: "the page could not be loaded: \(message)")
        case nil:
            guard page.isLocal else { return notLocal }
            let isLoaded = !page.isLoading
            var values = isLoaded ? await aftermath(options, on: page) : [:]
            values["url"] = .text(page.url?.absoluteString ?? "")
            values["title"] = .text(page.title)
            values["loaded"] = .flag(isLoaded)
            return done(action, values)
        }
    }

    // MARK: snapshot, console, screenshot

    private func snapshot(_ action: BrowserAction, of page: BrowserPage, ref: String?) async -> ControlOutcome {
        guard let reply = await browser.run("snapshot", ref.map { ["ref": $0] } ?? [:], on: page) else {
            return .failed(.unavailable, message: "the page could not be read; try again when it has loaded")
        }
        guard reply.ok, let values = Self.tree(in: reply) else { return refused(reply) }
        return done(action, values)
    }

    private static func tree(in reply: BrowserScriptReply) -> [String: ControlValue]? {
        guard let tree = reply.snapshot else { return nil }
        let bounded = BrowserStore.bounded(tree)
        return [
            "snapshot": .text(bounded.text), "url": .text(reply.url ?? ""), "title": .text(reply.title ?? ""),
            "truncated": .flag(bounded.wasCut || reply.truncated == true),
        ]
    }

    private func console(of page: BrowserPage) async -> ControlOutcome {
        guard let reply = await browser.run("console", on: page) else {
            return .failed(.unavailable, message: "the page could not be read; try again when it has loaded")
        }
        guard reply.ok else { return refused(reply) }
        page.reportedErrors = reply.errors ?? 0
        return done(.console, ["console": .text(reply.lines ?? "")])
    }

    private func screenshot(of page: BrowserPage) async -> ControlOutcome {
        browser.markDriven(page)
        guard let picture = await browser.display(for: page).screenshot() else {
            return .failed(.unavailable, message: "no picture could be taken of the page; try again when it has loaded")
        }
        return done(
            .screenshot,
            [
                "image": .text(picture.jpeg.base64EncodedString()), "width": .text(String(picture.width)),
                "height": .text(String(picture.height)),
            ])
    }

    // MARK: click, fill, press

    private func act(_ action: BrowserAction, _ step: PageStep, _ options: BrowserOptions, on page: BrowserPage) async
        -> ControlOutcome
    {
        let session = page.session
        let address = page.url
        let known = Set(browser.tabs[session]?.pages.map(\.id) ?? [])
        let display = browser.display(for: page)
        display.beginDriving(acceptsDialogs: options.acceptsDialogs)
        page.isActing = true
        let reply = await browser.run(action.name, step.arguments, on: page)
        var values = step.echo
        if reply?.ok == true {
            // What the action set off — a navigation, a new tab — shows a moment later.
            try? await Task.sleep(for: .milliseconds(80))
            let current = browser.agentPage(of: session) ?? page
            values.merge(await aftermath(options, on: current)) { _, new in new }
            if current.id != page.id, !known.contains(current.id) { values["opened"] = .text(current.id.name) }
        }
        page.isActing = false
        let dialogs = display.endDriving()
        guard let reply else {
            return .failed(.unavailable, message: "the page could not carry out the action")
        }
        guard reply.ok else { return refused(reply) }
        if !dialogs.isEmpty { values["dialog"] = .text(dialogs.joined(separator: "; ")) }
        if values["opened"] == nil, let url = page.url, url != address, page.isLocal {
            values["url"] = .text(url.absoluteString)
        } else if values["snapshot"] == nil {
            values["url"] = nil
        }
        return done(action, values)
    }

    /// What there is to say about a page after an action (ADR-0039): the errors its console got, and — when
    /// asked for — the page itself, once it has come to rest.
    private func aftermath(_ options: BrowserOptions, on page: BrowserPage) async -> [String: ControlValue] {
        let rest = await settle(page, thoroughly: options.snapshot)
        var values: [String: ControlValue] = [:]
        if let errors = rest?.errors {
            // Another document counts from zero.
            if errors > page.reportedErrors {
                values["errors"] = .text("\(errors - page.reportedErrors) (kovan browser console)")
            }
            page.reportedErrors = errors
        }
        if page.hasContent, !page.isLocal {
            values["note"] = .text("the page went to a site outside this computer; it is not read there")
            return values
        }
        guard options.snapshot else { return values }
        if let reply = await browser.run("snapshot", on: page), reply.ok, let tree = Self.tree(in: reply) {
            values.merge(tree) { _, new in new }
        } else {
            values["note"] = .text("the page could not be read yet; take a snapshot")
        }
        return values
    }

    /// Waits until a page has come to rest: it has loaded and its document stopped changing. A page that
    /// never rests — a clock, an animation — is left after a moment.
    /// - Parameter thoroughly: false looks once and does not wait.
    /// - Returns: the last look at the page; nil when it cannot be looked at.
    private func settle(_ page: BrowserPage, thoroughly: Bool) async -> BrowserScriptReply? {
        var last = page.isLocal ? await browser.run("pulse", on: page) : nil
        guard thoroughly else { return last }
        let clock = ContinuousClock()
        let start = clock.now
        while browser.page(page.id) != nil, page.failure == nil {
            let elapsed = start.duration(to: clock.now)
            guard elapsed < (page.isLoading ? .seconds(3) : .milliseconds(1200)) else { break }
            // A page that cannot be looked at and does not load will not come to rest by waiting.
            if last == nil, !page.isLoading { break }
            try? await Task.sleep(for: .milliseconds(120))
            let next = page.isLocal ? await browser.run("pulse", on: page) : nil
            let isQuiet = next != nil && next?.changes == last?.changes && next?.met == true
            last = next
            if isQuiet, !page.isLoading { break }
        }
        return last
    }

    // MARK: wait

    private func waitInBrowser(
        for condition: BrowserWaitCondition, timeout: Double, _ options: BrowserOptions, in session: SessionID
    ) async -> ControlOutcome {
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(Int(min(timeout, BrowserAction.maximumWait) * 1000))
        while true {
            guard let page = browser.agentPage(of: session), page.hasContent else { return noBrowser }
            guard page.isLocal else { return notLocal }
            browser.setAgentPage(page)
            if await holds(condition, on: page) {
                var values = options.snapshot ? await aftermath(options, on: page) : [:]
                values["met"] = .flag(true)
                return done(.wait(condition, timeout: timeout), values)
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
        return await browser.run("probe", ["kind": probe.kind, "value": probe.value], on: page)?.met == true
    }

    // MARK: Tabs

    /// The session's pages, one line each. A page that is not served from this Mac is the user's own
    /// business: it is counted, and nothing about it is said (ADR-0039).
    private func tabList(of session: SessionID) -> String {
        guard let group = browser.tabs[session] else { return "no tab is open" }
        let current = browser.agentPage(of: session)?.id
        return group.pages.map { page in
            var parts = [page.id.name]
            if page.url == nil {
                parts.append("(empty)")
            } else if page.url.map(BrowserAddress.isLoopback) == true {
                parts.append(page.url?.absoluteString ?? "")
                if !page.title.isEmpty { parts.append("— \(ControlText.clean(page.title, limit: 120))") }
                if page.failure != nil { parts.append("(not loaded)") }
            } else {
                parts.append("(a site outside this computer)")
            }
            if page.id == current { parts.append("[current]") }
            if page.id == group.shownID { parts.append("[shown]") }
            return parts.joined(separator: " ")
        }.joined(separator: "\n")
    }

    private func selectTab(_ name: String, _ options: BrowserOptions, in session: SessionID) async -> ControlOutcome {
        guard let page = tab(name, in: session) else { return noSuchTab(name) }
        guard isAgents(page) else { return notLocal }
        browser.setAgentPage(page)
        browser.show(page)
        var values = options.snapshot && page.isLocal ? await aftermath(options, on: page) : [:]
        values["tab"] = .text(name)
        values["url"] = .text(page.url?.absoluteString ?? "")
        values["title"] = .text(page.title)
        return done(.selectTab(name), values)
    }

    private func closeTab(_ name: String?, in session: SessionID) -> ControlOutcome {
        let action = BrowserAction.close(tab: name)
        guard let group = browser.tabs[session] else { return done(action, ["closed": .flag(false)]) }
        let page: BrowserPage?
        if let name {
            guard let named = tab(name, in: session) else { return noSuchTab(name) }
            page = named
        } else {
            page = browser.agentPage(of: session)
        }
        // A site the user opened beside others is not the agent's to close; the only page always was.
        guard let page, isAgents(page) || (name == nil && group.pages.count == 1) else { return notLocal }
        browser.closePage(page)
        return done(action, ["closed": .flag(true)])
    }

    private func tab(_ name: String, in session: SessionID) -> BrowserPage? {
        browser.tabs[session]?.pages.first { $0.id.name == name }
    }

    /// Whether a page is one an agent may choose or close: empty, or of this Mac — loaded or not.
    private func isAgents(_ page: BrowserPage) -> Bool {
        page.url.map(BrowserAddress.isLoopback) ?? true
    }

    // MARK: Answers

    private func refused(_ reply: BrowserScriptReply) -> ControlOutcome {
        let code = reply.code.flatMap(ControlError.init(rawValue:)) ?? .unavailable
        return .failed(code, message: ControlText.clean(reply.message ?? "", limit: ControlText.bodyLimit))
    }

    private func noSuchTab(_ name: String) -> ControlOutcome {
        .failed(.noSuchTab, message: "no tab \(name); see kovan browser tabs")
    }

    private var notLocal: ControlOutcome {
        .failed(
            .unavailable,
            message: "the page in the browser pane is not served from this computer; kovan browser works on "
                + "local pages only (kovan browser open <port>, or another tab of kovan browser tabs)")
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
