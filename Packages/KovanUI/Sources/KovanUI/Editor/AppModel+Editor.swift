import Foundation
import KovanCore

/// A tab of the tab strip: a terminal session, an editor (design §15.9), the changes of a session's
/// working tree (design §15.10), a session's browser (design §15.12) or the device a session runs (design
/// §15.15).
enum TabRef: Hashable {
    case session(SessionID)
    case editor(EditorID)
    /// The changes tab of a session; there is at most one per session.
    case changes(SessionID)
    /// The browser tab of a session; there is at most one per session.
    case browser(SessionID)
    /// The device tab of a session that runs an emulator; there is at most one per session.
    case device(SessionID)
}

extension AppModel {
    /// Opens a local file of a session's explorer in an editor tab of the session's group (design §15.9).
    /// - Parameter focus: give the editor the keyboard (a double click, ⏎); a single click leaves it in
    ///   the explorer.
    public func openInEditor(_ path: String, from session: SessionID, focus: Bool = false) {
        guard let runtime = sessions.sessions[session], !runtime.explorerLocation.isRemote else { return }
        editors.open(URL(fileURLWithPath: path), in: runtime.meta.groupID, focus: focus)
    }

    /// Saves the editor in front (File → Save, ⌘S outside the editor).
    public func saveActiveEditor() {
        guard let id = editors.activeEditorID else { return }
        editors.save(id)
    }

    /// Whether an editor is in front and can be saved.
    public var canSaveActiveEditor: Bool {
        editors.activeDocument?.phase == .ready
    }

    /// ⇧⌘V: switches the Markdown file in front between its text and its preview.
    public func togglePreviewOfActiveEditor() {
        guard let id = editors.activeEditorID else { return }
        editors.togglePreview(id)
    }

    /// Whether a Markdown file is in front.
    public var canTogglePreview: Bool {
        editors.activeDocument.map { $0.supportsPreview && $0.phase == .ready } ?? false
    }

    /// The tabs of a group in strip order: its terminals, then its editors, then the changes tabs, the
    /// browser tabs and the device tabs of its terminals.
    func tabs(in group: GroupID) -> [TabRef] {
        let terminals = sessions.sessions(in: group)
        return terminals.map { .session($0.id) } + editors.documents(in: group).map { .editor($0.id) }
            + terminals.filter { changes.panes[$0.id] != nil }.map { .changes($0.id) }
            + terminals.filter { browser.pages[$0.id] != nil }.map { .browser($0.id) }
            + terminals.filter { devices.screens.screens[$0.id] != nil }.map { .device($0.id) }
    }

    /// The tab in front of the content area: an editor, a changes tab or a browser tab when one is, else
    /// the active terminal.
    var frontTab: TabRef? {
        if let editor = editors.activeEditorID { return .editor(editor) }
        if let session = changes.activeID, changes.panes[session] != nil { return .changes(session) }
        if let session = browser.activeID, browser.pages[session] != nil { return .browser(session) }
        if let session = devices.screens.activeID, devices.screens.screens[session] != nil { return .device(session) }
        return sessions.activeSessionID.map { .session($0) }
    }

    /// Whether a tab that is not a terminal fills the front; the active terminal is then behind it.
    public var isTerminalBehind: Bool {
        editors.activeEditorID != nil || changes.activePane != nil || browser.activePage != nil
            || devices.screens.activeScreen != nil
    }

    /// The kinds of tab that are not terminals; one of them at most fills the front.
    enum FrontKind {
        case editor, changes, browser, device
    }

    /// A tab came to the front: the tabs of the other kinds that filled it step back.
    /// - Parameter kind: the kind that stays in front; nil when a terminal took it.
    func clearFront(except kind: FrontKind?) {
        if kind != .editor { editors.deactivate() }
        if kind != .changes { changes.deactivate() }
        if kind != .browser { browser.deactivate() }
        if kind != .device { devices.screens.deactivate() }
    }

    /// Brings a tab to the front.
    func focus(_ tab: TabRef) {
        switch tab {
        case .session(let id): sessions.focus(id)
        case .editor(let id): editors.activate(id, focus: true)
        case .changes(let id): changes.activate(id)
        case .browser(let id): browser.activate(id)
        case .device(let id): devices.screens.activate(id)
        }
    }
}
