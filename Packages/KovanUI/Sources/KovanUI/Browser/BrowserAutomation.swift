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
    /// Whether the condition holds (`probe`), or the document is complete (`pulse`).
    var met: Bool?
    /// How often the document has changed (`pulse`).
    var changes: Int?
    /// How many errors the page's console has (`pulse`, `console`).
    var errors: Int?
    /// The page's console, one line each (`console`).
    var lines: String?
}

/// Reading and driving a page for a process of its session — `kovan browser` (ADR-0029).
extension BrowserStore {
    /// The most bytes of a snapshot that are answered; a longer one loses its end.
    static let maxSnapshotBytes = 200_000

    /// The page a session's agent works on: the one it worked on last, whatever the user looks at
    /// meanwhile; before that the page on show.
    func agentPage(of session: SessionID) -> BrowserPage? {
        guard let group = tabs[session] else { return nil }
        return group.page(group.agentID) ?? group.shown
    }

    /// Runs one action of the automation script on a page and notes that the page is driven.
    /// - Returns: nil when there is no page or it could not run the script.
    func run(_ action: String, _ arguments: [String: String] = [:], on page: BrowserPage) async -> BrowserScriptReply? {
        guard page.hasContent else { return nil }
        markDriven(page)
        guard let json = await display(for: page).run(action, arguments: arguments) else { return nil }
        return try? JSONDecoder().decode(BrowserScriptReply.self, from: Data(json.utf8))
    }

    /// The pane says for a moment that an agent drives the page.
    func markDriven(_ page: BrowserPage) {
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
