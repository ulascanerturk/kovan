import Foundation
import KovanCore
import Observation

/// How the changes pane lays out old and new lines.
public enum ChangesViewMode: String, Sendable, CaseIterable {
    /// One column: removed lines above the added ones.
    case unified
    /// Two columns: the old text on the left, the new on the right.
    case sideBySide
}

/// The changes of one session's working tree, as its changes tab shows them (design §15.10).
@MainActor
@Observable
public final class ChangesPane: Identifiable {
    /// Where reading the changes stands.
    public enum Phase: Equatable {
        /// Not read yet.
        case idle
        /// Git is running.
        case loading
        /// ``ChangesPane/snapshot`` is what git reported last.
        case loaded
        /// The last read failed.
        case failed(WorkingTreeDiffError)
    }

    /// The session whose directory the pane shows; also the pane's identity.
    public nonisolated let id: SessionID
    /// Where reading the changes stands.
    public internal(set) var phase = Phase.idle
    /// What git reported last; kept while a newer read is under way.
    public internal(set) var snapshot: WorkingTreeSnapshot?
    /// Files the user folded.
    public internal(set) var collapsed: Set<String> = []
    /// Files folded by default (large, binary) that the user unfolded.
    public internal(set) var expanded: Set<String> = []
    /// The comments left on lines, in the order they were written (design §15.10). In memory only.
    internal(set) var comments: [ChangeComment] = []
    /// The comment being written.
    internal(set) var draft: CommentDraft?
    /// Whether the comments were handed to the agent and wait for its turn to end; they cannot be changed
    /// meanwhile.
    public internal(set) var commentsAreQueued = false
    /// Whether the working tree may have changed while the pane was off screen.
    @ObservationIgnored var isStale = true
    @ObservationIgnored var reading: Task<Void, Never>?
    @ObservationIgnored var scheduled: Task<Void, Never>?

    init(id: SessionID) {
        self.id = id
    }

    /// The most changed lines of a file that are shown without asking.
    public static let largeFileLines = 2000

    /// Whether a file's lines are shown: as the user left it, else unfolded unless it is large or has
    /// nothing to show.
    public func isExpanded(_ file: ChangedFile) -> Bool {
        if collapsed.contains(file.path) { return false }
        if expanded.contains(file.path) { return true }
        return !file.hunks.isEmpty && file.lineCount <= Self.largeFileLines
    }
}

/// The changes tabs of the window (design §15.10): at most one per session, read through the
/// ``WorkingTreeDiffing`` port. Like editor tabs they are not sessions; a changes tab can be the tab in
/// front or a pane beside others.
@MainActor
@Observable
public final class ChangesStore {
    /// The open changes tabs by their session.
    public private(set) var panes: [SessionID: ChangesPane] = [:]
    /// The changes tab in front of the content area, if one is.
    public private(set) var activeID: SessionID?
    /// How the lines are laid out; the last choice applies to every pane. In memory only.
    public var mode = ChangesViewMode.unified
    /// Reads working trees; set by the app. Nil leaves every pane without content.
    @ObservationIgnored public var service: (any WorkingTreeDiffing)?
    /// How long the working tree must stay quiet before it is read again.
    @ObservationIgnored public var quietPeriod: Duration = .milliseconds(300)
    /// The directory of a session; set by the app model.
    @ObservationIgnored var directory: (@MainActor (SessionID) -> URL?)?
    /// Called when a changes tab came to the front.
    @ObservationIgnored var onActivate: (@MainActor (SessionID) -> Void)?
    /// Called after a changes tab closed.
    @ObservationIgnored var onClosed: (@MainActor (SessionID) -> Void)?
    /// Called when the tab in front closed and nothing took its place: the terminal behind comes back.
    @ObservationIgnored var onFrontReleased: (@MainActor () -> Void)?
    /// Asked when the changes tab in front closed: true when the pane beside it took the focus.
    @ObservationIgnored var focusSuccessor: (@MainActor (SessionID) -> Bool)?

    /// Creates an empty store.
    public init() {}

    /// The changes tab in front.
    public var activePane: ChangesPane? { activeID.flatMap { panes[$0] } }

    // MARK: Intents

    /// Opens the changes tab of a session without bringing it to the front; one that is open is returned.
    @discardableResult
    public func open(for session: SessionID) -> ChangesPane {
        if let pane = panes[session] { return pane }
        let pane = ChangesPane(id: session)
        panes[session] = pane
        return pane
    }

    /// Brings a session's changes tab to the front.
    public func activate(_ session: SessionID) {
        guard panes[session] != nil else { return }
        activeID = session
        onActivate?(session)
    }

    /// Sends the changes tab in front to the background; another tab takes the content area.
    public func deactivate() {
        activeID = nil
    }

    /// Closes a session's changes tab.
    public func close(_ session: SessionID) {
        guard let pane = panes[session] else { return }
        pane.reading?.cancel()
        pane.scheduled?.cancel()
        panes[session] = nil
        defer { onClosed?(session) }
        guard activeID == session else { return }
        activeID = nil
        if focusSuccessor?(session) == true { return }
        onFrontReleased?()
    }

    /// Closes the tabs whose session is gone.
    func closeOrphans(isAlive: (SessionID) -> Bool) {
        for session in panes.keys where !isAlive(session) { close(session) }
    }

    /// Reads a session's working tree now. A read under way is replaced; what was shown stays until the
    /// new answer is there.
    public func refresh(_ session: SessionID) {
        guard let pane = panes[session] else { return }
        pane.scheduled?.cancel()
        pane.reading?.cancel()
        pane.isStale = false
        guard let service, let directory = directory?(session) else {
            pane.phase = .failed(.notARepository)
            pane.snapshot = nil
            return
        }
        pane.phase = .loading
        pane.reading = Task { [weak self, weak pane] in
            let result = await service.snapshot(of: directory)
            guard !Task.isCancelled, let pane, self?.panes[session] === pane else { return }
            switch result {
            case .success(let snapshot):
                pane.snapshot = snapshot
                pane.phase = .loaded
            case .failure(let error):
                pane.snapshot = nil
                pane.phase = .failed(error)
            }
        }
    }

    /// Reads a session's working tree once it has been quiet for ``quietPeriod``; a newer call moves the
    /// read back. For changes reported while the pane is on screen.
    func scheduleRefresh(_ session: SessionID) {
        guard let pane = panes[session] else { return }
        pane.scheduled?.cancel()
        let delay = quietPeriod
        pane.scheduled = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.refresh(session)
        }
    }

    // MARK: Comments

    /// Opens the comment field under a line. A draft with text in it is kept as a comment first.
    func beginComment(on line: ChangeLine, of file: ChangedFile, in session: SessionID) {
        guard let pane = panes[session], !pane.commentsAreQueued else { return }
        commitDraft(in: session)
        pane.draft = CommentDraft(path: file.path, line: line, text: "")
    }

    /// Opens the comment field with an existing comment's text.
    func editComment(_ id: UUID, in session: SessionID) {
        guard let pane = panes[session], !pane.commentsAreQueued,
            let comment = pane.comments.first(where: { $0.id == id })
        else { return }
        commitDraft(in: session)
        let line = ChangeLine(
            kind: comment.kind, oldNumber: comment.oldNumber, newNumber: comment.newNumber, text: comment.quote)
        pane.draft = CommentDraft(path: comment.path, line: line, text: comment.text, editing: id)
    }

    /// Sets the text of the comment field.
    func setDraftText(_ text: String, in session: SessionID) {
        panes[session]?.draft?.text = text
    }

    /// Keeps the draft as a comment; an empty one is dropped — and an existing comment emptied is removed.
    func commitDraft(in session: SessionID) {
        guard let pane = panes[session], let draft = pane.draft else { return }
        pane.draft = nil
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editing = draft.editing {
            guard let index = pane.comments.firstIndex(where: { $0.id == editing }) else { return }
            if text.isEmpty { pane.comments.remove(at: index) } else { pane.comments[index].text = text }
        } else if !text.isEmpty {
            pane.comments.append(ChangeComment(path: draft.path, line: draft.line, text: text))
        }
    }

    /// Closes the comment field without keeping what is in it.
    func cancelDraft(in session: SessionID) {
        panes[session]?.draft = nil
    }

    /// Removes one comment.
    func removeComment(_ id: UUID, in session: SessionID) {
        guard let pane = panes[session], !pane.commentsAreQueued else { return }
        pane.comments.removeAll { $0.id == id }
    }

    /// Removes every comment and the draft: the user cleared them, or the agent has them now.
    func clearComments(in session: SessionID) {
        guard let pane = panes[session] else { return }
        pane.comments = []
        pane.draft = nil
        pane.commentsAreQueued = false
    }

    /// Marks the comments as waiting for the agent's turn to end, or as editable again.
    func setCommentsQueued(_ queued: Bool, in session: SessionID) {
        panes[session]?.commentsAreQueued = queued
    }

    /// Folds or unfolds a file of a pane.
    public func toggle(_ file: ChangedFile, in session: SessionID) {
        guard let pane = panes[session] else { return }
        if pane.isExpanded(file) {
            pane.expanded.remove(file.path)
            pane.collapsed.insert(file.path)
        } else {
            pane.collapsed.remove(file.path)
            pane.expanded.insert(file.path)
        }
    }
}
