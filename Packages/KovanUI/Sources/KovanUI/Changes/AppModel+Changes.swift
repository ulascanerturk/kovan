import Foundation
import KovanCore

/// The changes tab of a session (design §15.10): opening it beside its terminal and keeping it fresh.
extension AppModel {
    /// The session whose changes ⌥⌘G shows: the one of the changes tab in front, else the active one.
    var changesTarget: SessionID? {
        if case .changes(let id) = frontTab { return id }
        return sessions.activeSessionID
    }

    /// Whether ⌥⌘G has a session to work on.
    public var canToggleChanges: Bool { changesTarget != nil }

    /// Whether a session's changes tab is drawn: in front, or as a pane of the layout on screen.
    func isChangesVisible(_ session: SessionID) -> Bool {
        changes.panes[session] != nil && (frontTab == .changes(session) || isOnScreen(.changes(session)))
    }

    /// Whether the changes of the session ⌥⌘G works on are on screen.
    public var isChangesOnScreen: Bool { changesTarget.map(isChangesVisible) ?? false }

    /// ⌥⌘G, the pane header button: opens the changes of the active terminal in a pane beside it — the
    /// keyboard stays in the terminal — or closes them when they are on screen. Where the group has no
    /// room for another pane, the changes come to the front as a tab.
    public func toggleChanges() {
        guard let session = changesTarget, let runtime = sessions.sessions[session] else { return }
        let tab = TabRef.changes(session)
        if isChangesVisible(session) {
            changes.close(session)
            return
        }
        changes.open(for: session)
        let group = runtime.meta.groupID
        if let front = frontTab, groupID(of: front) == group {
            // Beside its terminal when that is on screen, else beside the tab in front.
            let terminal = TabRef.session(session)
            let anchor = front == terminal || visibleLayout?.contains(terminal) == true ? terminal : front
            addPane(tab, beside: anchor, axis: .sideBySide, in: group)
        }
        // Coming on screen is what reads the working tree: once, however the pane got there.
        syncPanes()
        if !isChangesVisible(session) { focus(tab) }
        refreshVisibleChanges()
    }

    /// A session's working tree may have changed (a tool ran, a turn or a shell command ended): its
    /// changes are read again — soon when they are on screen, else when they next come on screen.
    func changesMayBeStale(_ session: SessionID) {
        guard let pane = changes.panes[session] else { return }
        if isChangesVisible(session) {
            changes.scheduleRefresh(session)
        } else {
            pane.isStale = true
        }
    }

    /// Reads the changes that came on screen and are stale; called whenever the panes change.
    func refreshVisibleChanges() {
        for (session, pane) in changes.panes where pane.isStale && isChangesVisible(session) {
            changes.refresh(session)
        }
    }

    // MARK: Comments

    /// Whether comments can be left on a session's changes: it runs an agent that could receive them.
    func allowsComments(on session: SessionID) -> Bool {
        sessions.sessions[session].map { $0.meta.agent != .none } ?? false
    }

    /// Whether the comments of a session's changes can be sent now: there are some, they are not waiting
    /// already, and the session has a running agent.
    func canSendComments(of session: SessionID) -> Bool {
        guard let pane = changes.panes[session], !pane.commentsAreQueued else { return false }
        return !pane.comments.isEmpty && sessions.canSendPrompt(to: session)
    }

    /// Sends the comments of a session's changes to its agent as one prompt (design §15.10): typed now
    /// when the agent waits at its prompt — the comments are then gone from the pane — or kept, marked
    /// as waiting, until its turn ends.
    public func sendComments(of session: SessionID) {
        changes.commitDraft(in: session)
        guard canSendComments(of: session), let pane = changes.panes[session] else { return }
        do {
            let delivery = try sessions.sendPrompt(ChangesPresentation.reviewPrompt(for: pane.comments), to: session)
            if delivery == .queued { changes.setCommentsQueued(true, in: session) }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Takes the waiting comments back: nothing is sent and they can be changed again.
    public func cancelQueuedComments(of session: SessionID) {
        sessions.cancelPendingPrompt(session)
        // A prompt of the autopilot that waited with them is given up as well.
        autopilot.prompts.remove(session)
        changes.setCommentsQueued(false, in: session)
    }

    /// The paths the hook events of a session named as written, for the changes pane's attribution.
    func writtenFiles(of session: SessionID) -> Set<String> {
        sessions.sessions[session]?.writtenFiles ?? []
    }
}
