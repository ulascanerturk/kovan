import Foundation
import KovanCore

/// A comment the user left on a line of the changes (design §15.10). In memory only: a comment is part
/// of a prompt, and prompts are never stored (§18.3).
struct ChangeComment: Identifiable, Equatable {
    let id: UUID
    /// The file, relative to the repository root.
    var path: String
    /// The line the comment is on: ``ChangeLine/id``.
    var lineID: String
    /// The line's number in the old file, if it has one.
    var oldNumber: Int?
    /// The line's number in the new file, if it has one.
    var newNumber: Int?
    /// Whether the line was added, removed or unchanged.
    var kind: ChangeLine.Kind
    /// The line's text when the comment was written; it stays when the line later changes.
    var quote: String
    /// What the user wrote.
    var text: String

    /// The number the line is known by: the new file's, or the old file's for a removed line.
    var lineNumber: Int { newNumber ?? oldNumber ?? 0 }

    init(id: UUID = UUID(), path: String, line: ChangeLine, text: String) {
        self.id = id
        self.path = path
        lineID = line.id
        oldNumber = line.oldNumber
        newNumber = line.newNumber
        kind = line.kind
        quote = line.text
        self.text = text
    }
}

/// The comment being written: one at a time per pane.
struct CommentDraft: Equatable {
    /// The file of the line.
    var path: String
    /// The line the comment is for.
    var line: ChangeLine
    /// What is in the field.
    var text: String
    /// The comment being changed; nil for a new one.
    var editing: UUID?
}
