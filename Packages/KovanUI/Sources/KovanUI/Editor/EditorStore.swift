import Foundation
import KovanCore
import Observation

/// The open editor tabs of the window and the one in front (design §15.9, ADR-0021).
///
/// Editors are not sessions: they live only in memory, per tab group, after the group's terminals in
/// the tab strip. While one is in front the group's terminal is in the background; `AppModel` wires
/// ``onActivate`` and ``onFrontReleased`` to the session store for that.
@MainActor
@Observable
public final class EditorStore {
    /// Every open editor.
    public private(set) var documents: [EditorID: EditorDocument] = [:]
    /// The editor in front of the content area; nil when a terminal is.
    public private(set) var activeEditorID: EditorID?
    /// Opening order; the tab strip shows a group's editors in it.
    private var order: [EditorID] = []

    /// Reads and writes the files; set by the app. Without it nothing opens.
    @ObservationIgnored public var files: (any TextFileStoring)?
    /// Makes the editor surface the first time a file opens; tests replace it.
    @ObservationIgnored public var makeDisplay: @MainActor () -> any EditorDisplaying = { EditorWebHost() }
    /// An editor came to the front.
    @ObservationIgnored var onActivate: (@MainActor (EditorDocument) -> Void)?
    /// The editor in front was closed and no other editor of its group took its place.
    @ObservationIgnored var onFrontReleased: (@MainActor () -> Void)?
    /// Asks the user whether to save an editor with unsaved changes before it closes; set by the app.
    /// Without it such an editor closes at once.
    @ObservationIgnored public var onConfirmClose: (@MainActor (EditorID) -> Void)?
    /// Opens a file with its default application; set by `AppModel`.
    @ObservationIgnored var openExternally: (@MainActor (URL) -> Void)?

    @ObservationIgnored private var displayStorage: (any EditorDisplaying)?
    /// Editors that close once their save succeeds.
    @ObservationIgnored private var closeAfterSave: Set<EditorID> = []
    /// Editors whose next save writes whatever is on disk.
    @ObservationIgnored private var overwriteOnSave: Set<EditorID> = []
    /// The editor whose model the surface shows.
    @ObservationIgnored private var shownOnSurface: EditorID?
    /// An editor was closed.
    @ObservationIgnored var onClosed: (@MainActor (EditorID) -> Void)?
    /// Asked when the editor in front of a group closed, before another editor takes its place: true
    /// when someone else — the pane beside it (design §15.4) — took the focus.
    @ObservationIgnored var focusSuccessor: (@MainActor (GroupID) -> Bool)?
    /// The mode chosen last for a Markdown file; the next one opens in it (in memory only).
    public private(set) var lastPreviewMode: EditorPreviewMode = .editor

    /// Creates an empty store.
    public init() {}

    // MARK: Reading

    /// The editor in front, if any.
    public var activeDocument: EditorDocument? { activeEditorID.flatMap { documents[$0] } }

    /// The editors of a group in tab order.
    public func documents(in group: GroupID) -> [EditorDocument] {
        order.compactMap { documents[$0] }.filter { $0.groupID == group }
    }

    /// Every editor, in the order the tabs were opened.
    public var openDocuments: [EditorDocument] {
        order.compactMap { documents[$0] }
    }

    /// Editors with changes that are not on disk.
    public var unsavedDocuments: [EditorDocument] {
        order.compactMap { documents[$0] }.filter(\.isDirty)
    }

    /// Shows a file's model on the editor surface and remembers which one is there.
    private func showOnSurface(_ id: EditorID) {
        display.show(id)
        shownOnSurface = id
    }

    /// Puts an editor on the surface without bringing it to the front: the editor pane of a split shows
    /// it while the terminal beside it has the focus (design §15.4).
    public func present(_ id: EditorID) {
        guard let document = documents[id], document.phase == .ready, shownOnSurface != id else { return }
        showOnSurface(id)
    }

    /// The editor surface, made on first use.
    public var display: any EditorDisplaying {
        if let displayStorage { return displayStorage }
        let made = makeDisplay()
        made.onEvent = { [weak self] event in self?.handle(event) }
        displayStorage = made
        return made
    }

    // MARK: Intents

    /// Opens a file in an editor tab of a group and brings it to the front; a file that is already
    /// open in the group comes to the front instead.
    @discardableResult
    public func open(_ url: URL, in group: GroupID, focus: Bool = false) -> EditorID {
        let document = EditorDocument(url: url, groupID: group)
        if let existing = documents(in: group).first(where: { $0.resolvedPath == document.resolvedPath }) {
            activate(existing.id, focus: focus)
            return existing.id
        }
        documents[document.id] = document
        order.append(document.id)
        activate(document.id, focus: focus)
        load(document, focus: focus)
        return document.id
    }

    /// Brings an editor to the front. A file without unsaved changes that changed on disk is read again.
    public func activate(_ id: EditorID, focus: Bool = false) {
        guard let document = documents[id] else { return }
        activeEditorID = id
        onActivate?(document)
        guard document.phase == .ready else { return }
        showOnSurface(id)
        if focus { display.focus() }
        refreshIfChanged(document)
    }

    /// Sends the editor in front to the background; a terminal takes the content area.
    public func deactivate() {
        activeEditorID = nil
    }

    /// Gives the keyboard to the editor in front.
    public func focusActive() {
        guard let document = activeDocument, document.phase == .ready else { return }
        display.focus()
    }

    /// Closes an editor the way a user command does: unsaved changes are asked about first.
    public func requestClose(_ id: EditorID) {
        guard let document = documents[id] else { return }
        if document.isDirty, let onConfirmClose {
            onConfirmClose(id)
        } else {
            close(id)
        }
    }

    /// Closes an editor without saving. The previous editor of its group takes its place in front.
    public func close(_ id: EditorID) {
        guard let document = documents[id] else { return }
        let siblings = documents(in: document.groupID)
        let index = siblings.firstIndex { $0.id == id } ?? 0
        documents[id] = nil
        order.removeAll { $0 == id }
        closeAfterSave.remove(id)
        overwriteOnSave.remove(id)
        displayStorage?.close(id)
        if shownOnSurface == id { shownOnSurface = nil }
        defer { onClosed?(id) }
        guard activeEditorID == id else { return }
        activeEditorID = nil
        if focusSuccessor?(document.groupID) == true { return }
        let remaining = siblings.filter { $0.id != id }
        if !remaining.isEmpty {
            activate(remaining[max(0, min(index - 1, remaining.count - 1))].id)
        } else {
            activeEditorID = nil
            onFrontReleased?()
        }
    }

    /// Closes every editor of a group without saving, for example when the group is removed.
    public func closeAll(in group: GroupID) {
        for document in documents(in: group) { close(document.id) }
    }

    /// Saves an editor's text to its file.
    public func save(_ id: EditorID) {
        guard let document = documents[id], document.phase == .ready, !document.isSaving else { return }
        display.requestSave(id)
    }

    /// Saves, then closes the editor when the save succeeded (the "Kaydet" of the close question).
    public func saveAndClose(_ id: EditorID) {
        guard let document = documents[id] else { return }
        guard document.phase == .ready, document.isDirty else {
            close(id)
            return
        }
        closeAfterSave.insert(id)
        save(id)
    }

    /// Saves over a file that changed on disk.
    public func overwrite(_ id: EditorID) {
        guard documents[id] != nil else { return }
        overwriteOnSave.insert(id)
        save(id)
    }

    /// Replaces the editor's text with the file on disk; unsaved changes are dropped (undo still has them).
    public func reload(_ id: EditorID) {
        guard let document = documents[id], let files else { return }
        Task {
            do throws(TextFileError) {
                let contents = try await files.read(document.url)
                guard documents[id] === document else { return }
                document.stamp = contents.stamp
                document.hasByteOrderMark = contents.hasByteOrderMark
                document.notice = nil
                display.replace(id, text: contents.text)
            } catch {
                guard documents[id] === document else { return }
                document.notice = .saveFailed(Self.describe(error))
            }
        }
    }

    /// Shows a Markdown file as text, side by side with its preview, or as the preview only. The mode
    /// becomes the one the next Markdown file opens in.
    public func setPreviewMode(_ id: EditorID, _ mode: EditorPreviewMode) {
        guard let document = documents[id], document.supportsPreview else { return }
        document.previewMode = mode
        lastPreviewMode = mode
        if document.phase == .ready { display.setPreview(id, mode: mode) }
    }

    /// ⇧⌘V: the preview of a Markdown file, or its text again.
    public func togglePreview(_ id: EditorID) {
        guard let document = documents[id], document.supportsPreview else { return }
        setPreviewMode(id, document.previewMode == .preview ? .editor : .preview)
    }

    /// Whether the editor in front can be searched: its text is loaded.
    public var canFind: Bool {
        activeDocument?.phase == .ready
    }

    /// Runs a find command on the editor in front (design §15.8); the editor takes the keyboard. A
    /// Markdown file that shows its preview only gets its text beside the preview first: the search is
    /// the editor's and runs in the text. That does not change the mode the next Markdown file opens in.
    public func find(_ command: FindCommand) {
        guard let document = activeDocument, document.phase == .ready else { return }
        if document.previewMode == .preview {
            document.previewMode = .split
            display.setPreview(document.id, mode: .split)
        }
        if shownOnSurface != document.id { showOnSurface(document.id) }
        display.find(command)
    }

    /// Hides the notice of an editor.
    public func dismissNotice(_ id: EditorID) {
        documents[id]?.notice = nil
    }

    /// The current text of an editor, unsaved changes included: from the editor surface, or from the
    /// file when the surface has no model of it. Nil when there is neither.
    public func text(of id: EditorID) async -> String? {
        guard let document = documents[id] else { return nil }
        if document.phase == .ready, let text = await display.text(of: id) { return text }
        guard let files, let contents = try? await files.read(document.url) else { return nil }
        return contents.text
    }

    /// Opens an editor's file with its default application.
    public func openWithDefaultApplication(_ id: EditorID) {
        guard let document = documents[id] else { return }
        openExternally?(document.url)
    }

    // MARK: Loading and saving

    private func load(_ document: EditorDocument, focus: Bool, reopening: Bool = false) {
        guard let files else {
            document.phase = .failed(.failed(Strings.text("editor.error.unavailable")))
            return
        }
        Task {
            do throws(TextFileError) {
                let contents = try await files.read(document.url)
                guard documents[document.id] === document else { return }
                document.stamp = contents.stamp
                document.hasByteOrderMark = contents.hasByteOrderMark
                document.phase = .ready
                display.open(document.id, path: document.resolvedPath, text: contents.text)
                if document.supportsPreview {
                    if !reopening { document.previewMode = lastPreviewMode }
                    if document.previewMode != .editor { display.setPreview(document.id, mode: document.previewMode) }
                }
                if activeEditorID == document.id {
                    showOnSurface(document.id)
                    if focus { display.focus() }
                }
            } catch {
                guard documents[document.id] === document else { return }
                document.phase = .failed(error)
            }
        }
    }

    /// Reads the file again when it changed on disk and the editor has nothing unsaved.
    private func refreshIfChanged(_ document: EditorDocument) {
        guard !document.isDirty, !document.isSaving, let files else { return }
        Task {
            let current = await files.stamp(of: document.url)
            guard let current, current != document.stamp, !document.isDirty, !document.isSaving,
                documents[document.id] === document
            else { return }
            reload(document.id)
        }
    }

    private func write(_ id: EditorID, text: String, version: Int) {
        guard let document = documents[id], let files, !document.isSaving else { return }
        let expected = overwriteOnSave.remove(id) != nil ? nil : document.stamp
        document.isSaving = true
        Task {
            defer { document.isSaving = false }
            do throws(TextFileError) {
                let stamp = try await files.write(
                    text, to: document.url, byteOrderMark: document.hasByteOrderMark, expecting: expected)
                guard documents[id] === document else { return }
                document.stamp = stamp
                document.notice = nil
                display.markSaved(id, version: version)
                if closeAfterSave.remove(id) != nil { close(id) }
            } catch {
                guard documents[id] === document else { return }
                closeAfterSave.remove(id)
                document.notice = error == .changedOnDisk ? .changedOnDisk : .saveFailed(Self.describe(error))
            }
        }
    }

    // MARK: Events

    func handle(_ event: EditorDisplayEvent) {
        switch event {
        case .opened(let id, let language):
            documents[id]?.language = language
        case .dirty(let id, let dirty):
            documents[id]?.isDirty = dirty
        case .cursor(let id, let line, let column):
            documents[id]?.cursor = (line, column)
        case .save(let id, let text, let version):
            write(id, text: text, version: version)
        case .openLink(let id, let href):
            follow(href, from: id)
        case .restarted:
            reopenAll()
        case .findRequested(let command):
            find(command)
        }
    }

    /// Follows a link clicked in a preview: a web or mail address opens in its default application (the
    /// browser makes the request, not Kovan), a relative or absolute path opens in an editor tab of the
    /// same group; anything else is ignored.
    func follow(_ href: String, from id: EditorID) {
        guard let document = documents[id] else { return }
        if let target = Self.linkTarget(href, from: document) {
            switch target {
            case .external(let url): openExternally?(url)
            case .file(let url): open(url, in: document.groupID, focus: true)
            }
        }
    }

    /// Where a preview link leads.
    enum LinkTarget: Equatable {
        case external(URL)
        case file(URL)
    }

    /// Resolves a preview link of a document; nil for links Kovan does not follow.
    static func linkTarget(_ href: String, from document: EditorDocument) -> LinkTarget? {
        let trimmed = href.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() {
            return ["http", "https", "mailto"].contains(scheme) ? .external(url) : nil
        }
        guard !trimmed.hasPrefix("//") else { return nil }
        let pathPart = String(trimmed.prefix { $0 != "#" && $0 != "?" })
        guard !pathPart.isEmpty, let decoded = pathPart.removingPercentEncoding else { return nil }
        let directory = URL(fileURLWithPath: document.resolvedPath).deletingLastPathComponent()
        let url =
            decoded.hasPrefix("/")
            ? URL(fileURLWithPath: decoded) : directory.appendingPathComponent(decoded)
        return .file(url.standardizedFileURL)
    }

    /// The page started again: every file is read and opened anew; unsaved changes are gone.
    private func reopenAll() {
        shownOnSurface = nil
        for id in order {
            guard let document = documents[id] else { continue }
            if document.isDirty { document.notice = .editorRestarted }
            document.isDirty = false
            document.phase = .loading
            load(document, focus: false, reopening: true)
        }
    }

    /// A user-facing explanation of a file error.
    static func describe(_ error: TextFileError) -> String {
        switch error {
        case .notFound: Strings.text("editor.error.notFound")
        case .permissionDenied: Strings.text("editor.error.permission")
        case .notText: Strings.text("editor.error.notText")
        case .tooLarge(let size):
            Strings.format(
                "editor.error.tooLarge",
                ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        case .changedOnDisk: Strings.text("editor.notice.changedOnDisk")
        case .failed(let text): text
        }
    }
}
