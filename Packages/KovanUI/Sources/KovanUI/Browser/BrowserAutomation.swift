import Foundation
import KovanCore

/// What the automation script answered (ADR-0029); see `Resources/BrowserAutomation.js`.
struct BrowserScriptReply: Decodable, Equatable {
    /// Whether the action was carried out.
    var ok: Bool
    /// Why not: the raw value of a ``ControlError``.
    var code: String?
    /// Why not, in words for the caller.
    var message: String?
    /// The page as a tree of roles, names and states (`snapshot`).
    var snapshot: String?
    /// Whether the tree was cut at its limit (`snapshot`).
    var truncated: Bool?
    /// The page's address (`snapshot`).
    var url: String?
    /// The page's title (`snapshot`).
    var title: String?
    /// Whether the condition holds (`probe`).
    var met: Bool?
}

/// Reading and driving a tab's page for a process of its session — `kovan browser` (ADR-0029).
extension BrowserStore {
    /// The most bytes of a snapshot that are answered; a longer one loses its end.
    static let maxSnapshotBytes = 200_000

    /// Whether a session's tab has a page the script can work on.
    func hasPage(_ session: SessionID) -> Bool {
        guard let page = pages[session] else { return false }
        return page.url != nil && page.failure == nil
    }

    /// Whether a session's tab shows a page served from this Mac: the only kind `kovan browser` reads
    /// and drives (ADR-0029).
    func hasLocalPage(_ session: SessionID) -> Bool {
        guard hasPage(session), let url = pages[session]?.url else { return false }
        return BrowserAddress.isLoopback(url)
    }

    /// Runs one action of the automation script on a session's page and notes that the page is driven.
    /// - Returns: nil when the tab has no page or the page could not run the script.
    func run(_ action: String, _ arguments: [String: String] = [:], in session: SessionID) async -> BrowserScriptReply?
    {
        guard hasPage(session), let page = pages[session] else { return nil }
        markDriven(session)
        guard let json = await display(for: page).run(action, arguments: arguments) else { return nil }
        return try? JSONDecoder().decode(BrowserScriptReply.self, from: Data(json.utf8))
    }

    /// The pane says for a moment that an agent drives the page.
    func markDriven(_ session: SessionID) {
        guard let page = pages[session] else { return }
        page.drivenReset?.cancel()
        if !page.isDriven { page.isDriven = true }
        let period = drivenPeriod
        page.drivenReset = Task { [weak page] in
            try? await Task.sleep(for: period)
            guard !Task.isCancelled else { return }
            page?.isDriven = false
        }
    }

    /// A snapshot cut to ``maxSnapshotBytes`` at a line's end.
    /// - Returns: the text, and whether it was cut.
    static func bounded(_ snapshot: String) -> (text: String, wasCut: Bool) {
        guard snapshot.utf8.count > maxSnapshotBytes else { return (snapshot, false) }
        var kept: [Substring] = []
        var bytes = 0
        for line in snapshot.split(separator: "\n", omittingEmptySubsequences: false) {
            let size = line.utf8.count + 1
            guard bytes + size <= maxSnapshotBytes else { break }
            bytes += size
            kept.append(line)
        }
        return (kept.joined(separator: "\n"), true)
    }
}
