import Foundation
import KovanCore
import Observation

/// Identifies an editor tab; lives only as long as the tab (editors are not stored, ADR-0021).
public struct EditorID: Hashable, Sendable, CustomStringConvertible {
    /// The underlying value.
    public let raw: UUID

    /// A new identifier.
    public init() { raw = UUID() }

    /// The identifier as the bridge to the editor page writes it.
    public var description: String { raw.uuidString }
}

/// What an editor tab of a Markdown file shows (design §15.9, "Markdown önizlemesi").
public enum EditorPreviewMode: String, CaseIterable, Sendable {
    /// The editor only.
    case editor
    /// The editor and the preview side by side.
    case split
    /// The preview only.
    case preview
}

/// One file open in an editor tab (design §15.9).
@MainActor
@Observable
public final class EditorDocument: Identifiable {
    /// Where the editor is with the file.
    public enum Phase: Equatable, Sendable {
        /// The file is being read.
        case loading
        /// The file is in the editor.
        case ready
        /// The file could not be opened.
        case failed(TextFileError)
    }

    /// Something the user has to decide or know about the file.
    public enum Notice: Equatable, Sendable {
        /// Saving stopped because the file changed on disk since it was read.
        case changedOnDisk
        /// Saving failed; the text explains why.
        case saveFailed(String)
        /// The editor page was restarted; the text came again from disk and unsaved changes were lost.
        case editorRestarted
    }

    /// The tab's identifier.
    public let id: EditorID
    /// The file as it was opened.
    public let url: URL
    /// The tab group the tab belongs to.
    public let groupID: GroupID
    /// The file's path with symbolic links resolved; the same file opens once per group.
    public let resolvedPath: String
    /// Where the editor is with the file.
    public internal(set) var phase: Phase = .loading
    /// Whether the editor holds changes that are not on disk.
    public internal(set) var isDirty = false
    /// Whether a save is under way.
    public internal(set) var isSaving = false
    /// The language the editor chose from the file name, as the editor names it ("Swift", "Markdown").
    public internal(set) var language: String?
    /// The cursor's line and column, 1-based.
    public internal(set) var cursor = (line: 1, column: 1)
    /// What the user has to decide or know, if anything.
    public internal(set) var notice: Notice?
    /// What the tab shows; anything but ``EditorPreviewMode/editor`` only for Markdown files.
    public internal(set) var previewMode: EditorPreviewMode = .editor
    /// The file's stamp when it was read or last written.
    var stamp: TextFileStamp?
    /// Whether the file started with a byte order mark.
    var hasByteOrderMark = false

    init(id: EditorID = EditorID(), url: URL, groupID: GroupID) {
        self.id = id
        self.url = url
        self.groupID = groupID
        resolvedPath = url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// The tab title: the file name.
    public var title: String { url.lastPathComponent }

    /// Whether the file is Markdown and can be previewed.
    public var supportsPreview: Bool { Self.isMarkdown(url) }

    /// Whether a file name is Markdown's.
    static func isMarkdown(_ url: URL) -> Bool {
        ["md", "markdown", "mdx", "mdown", "mkd"].contains(url.pathExtension.lowercased())
    }

    /// The file's directory with the home directory abbreviated to `~`.
    public var directoryLine: String { url.deletingLastPathComponent().abbreviatedPath }
}
