import Foundation
import KovanCore

/// Turns a snapshot into what the changes pane draws (design §15.10). Pure functions.
enum ChangesPresentation {
    /// The files of a snapshot in two groups, each in path order: the ones the session's agent wrote,
    /// then the rest.
    static func sections(
        of snapshot: WorkingTreeSnapshot, writtenFiles: Set<String>
    ) -> (own: [ChangedFile], other: [ChangedFile]) {
        var own: [ChangedFile] = []
        var other: [ChangedFile] = []
        for file in snapshot.files.sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) {
            if isWritten(file, root: snapshot.root, writtenFiles: writtenFiles) {
                own.append(file)
            } else {
                other.append(file)
            }
        }
        return (own, other)
    }

    /// Whether a changed file is one the session's agent wrote: its path — or, for a rename, the old one —
    /// is among the paths the hook events named.
    static func isWritten(_ file: ChangedFile, root: URL, writtenFiles: Set<String>) -> Bool {
        guard !writtenFiles.isEmpty else { return false }
        return ([file.path] + [file.oldPath].compactMap { $0 }).contains { relative in
            pathForms(of: root.appendingPathComponent(relative)).contains { writtenFiles.contains($0) }
        }
    }

    /// The spellings a file is compared by: its standardized path, and that with symbolic links
    /// resolved (`/tmp/x` and `/private/tmp/x` are one file).
    static func pathForms(of url: URL) -> [String] {
        let standardized = url.standardizedFileURL
        return Array(Set([standardized.path, standardized.resolvingSymlinksInPath().path]))
    }

    /// A row of the side-by-side layout: the old line, the new line, or both.
    struct SideRow: Equatable, Identifiable {
        var old: ChangeLine?
        var new: ChangeLine?
        var id: String { "\(old?.id ?? "")|\(new?.id ?? "")" }
    }

    /// The lines of a hunk in two columns: an unchanged line on both sides, a run of removed lines
    /// paired with the added lines that follow it, what is left over alone on its side.
    static func sideRows(of hunk: ChangeHunk) -> [SideRow] {
        var rows: [SideRow] = []
        var removed: [ChangeLine] = []
        var added: [ChangeLine] = []
        func flush() {
            for index in 0..<max(removed.count, added.count) {
                rows.append(
                    SideRow(
                        old: index < removed.count ? removed[index] : nil,
                        new: index < added.count ? added[index] : nil))
            }
            removed = []
            added = []
        }
        for line in hunk.lines {
            switch line.kind {
            case .removed:
                // A removed line after added ones starts a new change.
                if !added.isEmpty { flush() }
                removed.append(line)
            case .added:
                added.append(line)
            case .context:
                flush()
                rows.append(SideRow(old: line, new: line))
            }
        }
        flush()
        return rows
    }

    // MARK: Comments

    /// The longest quote of a line in the prompt.
    static let quoteLimit = 200

    /// The comments in the order the prompt lists them: by file, then by line, then as written.
    static func sorted(_ comments: [ChangeComment]) -> [ChangeComment] {
        comments.enumerated().sorted { one, other in
            if one.element.path != other.element.path {
                return one.element.path.localizedStandardCompare(other.element.path) == .orderedAscending
            }
            if one.element.lineNumber != other.element.lineNumber {
                return one.element.lineNumber < other.element.lineNumber
            }
            return one.offset < other.offset
        }.map(\.element)
    }

    /// The one prompt that carries every comment to the agent (design §15.10): an opening line, then per
    /// comment its number, where it is, the line it is on and what the user wrote.
    static func reviewPrompt(for comments: [ChangeComment], language: String? = nil) -> String {
        var blocks = [Strings.text("changes.prompt.intro", language: language)]
        for (index, comment) in sorted(comments).enumerated() {
            let key =
                switch comment.kind {
                case .added: "changes.prompt.line.added"
                case .removed: "changes.prompt.line.removed"
                case .context: "changes.prompt.line.context"
                }
            let place = String(format: Strings.text(key, language: language), comment.lineNumber)
            var lines = ["\(index + 1). \(comment.path), \(place)"]
            let quote = comment.quote.trimmingCharacters(in: .whitespaces)
            if !quote.isEmpty {
                lines.append("   > " + (quote.count > quoteLimit ? String(quote.prefix(quoteLimit)) + "…" : quote))
            }
            for line in comment.text.split(whereSeparator: \.isNewline) { lines.append("   " + line) }
            blocks.append(lines.joined(separator: "\n"))
        }
        return blocks.joined(separator: "\n\n")
    }

    /// The comments on one line of a file.
    static func comments(on line: ChangeLine, of path: String, among comments: [ChangeComment]) -> [ChangeComment] {
        comments.filter { $0.path == path && $0.lineID == line.id }
    }

    /// The comments of a file whose line is no longer in its changes: the file was edited since.
    static func orphans(in file: ChangedFile, among comments: [ChangeComment]) -> [ChangeComment] {
        let present = Set(file.hunks.flatMap { $0.lines.map(\.id) })
        return comments.filter { $0.path == file.path && !present.contains($0.lineID) }
    }

    /// The comments on files that are no longer among the changes.
    static func detached(from snapshot: WorkingTreeSnapshot, among comments: [ChangeComment]) -> [ChangeComment] {
        let paths = Set(snapshot.files.map(\.path))
        return comments.filter { !paths.contains($0.path) }
    }

    /// The changes as text, for the side assistant: one block per file, the lines with their signs.
    /// Binary and omitted files are named only.
    static func text(of snapshot: WorkingTreeSnapshot, maxLines: Int) -> String {
        var lines: [String] = []
        for file in snapshot.files {
            guard lines.count < maxLines else { break }
            let name = file.oldPath.map { "\($0) → \(file.path)" } ?? file.path
            lines.append("=== \(name) (\(file.status.rawValue))")
            for hunk in file.hunks {
                let range = "-\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount)"
                lines.append("@@ \(range) @@ \(hunk.header)")
                for line in hunk.lines {
                    let sign = line.kind == .added ? "+" : (line.kind == .removed ? "-" : " ")
                    lines.append(sign + line.text)
                }
            }
        }
        return lines.prefix(maxLines).joined(separator: "\n")
    }
}
