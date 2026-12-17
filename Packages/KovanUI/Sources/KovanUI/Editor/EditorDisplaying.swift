import AppKit

/// What the editor page reports (design §15.9, "Köprü").
public enum EditorDisplayEvent: Equatable, Sendable {
    /// A file's model exists; the language is the editor's name for it.
    case opened(EditorID, language: String)
    /// The text differs from what is on disk, or no longer does.
    case dirty(EditorID, Bool)
    /// The cursor moved.
    case cursor(EditorID, line: Int, column: Int)
    /// The user saved (⌘S) or a save was requested: the text to write and the version it is.
    case save(EditorID, text: String, version: Int)
    /// A link in the preview was clicked; the text is its `href` as written.
    case openLink(EditorID, href: String)
    /// The page was started again (its process ended); every file has to be opened anew.
    case restarted
    /// A find key (⌘F, ⌘G, ⇧⌘G) was pressed in the page while its editor did not have the keyboard —
    /// in a preview, say.
    case findRequested(FindCommand)
}

/// The surface that edits the files of the editor tabs: one per window, one model per file.
/// `EditorWebHost` is the real one (Monaco in a web view, ADR-0021); tests use a fake.
@MainActor
public protocol EditorDisplaying: AnyObject {
    /// The view to put in the content area.
    var view: NSView { get }
    /// Receives what the page reports.
    var onEvent: (@MainActor (EditorDisplayEvent) -> Void)? { get set }
    /// Creates the model of a file.
    func open(_ id: EditorID, path: String, text: String)
    /// Shows a file's model.
    func show(_ id: EditorID)
    /// Gives the editor the keyboard.
    func focus()
    /// Disposes a file's model.
    func close(_ id: EditorID)
    /// Replaces the text with the file's contents on disk; the result counts as saved.
    func replace(_ id: EditorID, text: String)
    /// Asks for a ``EditorDisplayEvent/save(_:text:version:)`` with the current text.
    func requestSave(_ id: EditorID)
    /// Records that the given version of the text is on disk.
    func markSaved(_ id: EditorID, version: Int)
    /// Shows a Markdown file as text, side by side with its preview, or as the preview only.
    func setPreview(_ id: EditorID, mode: EditorPreviewMode)
    /// Runs a find command on the file that shows: the editor takes the keyboard and opens its find
    /// box, or moves to a match.
    func find(_ command: FindCommand)
    /// The current text of a file's model, unsaved changes included; nil when it has none.
    func text(of id: EditorID) async -> String?
}
