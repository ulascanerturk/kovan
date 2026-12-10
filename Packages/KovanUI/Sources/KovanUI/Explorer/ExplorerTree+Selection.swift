import Foundation
import KovanCore

/// Where the keyboard moves the explorer's selection.
public enum ExplorerSelectionMove: Sendable {
    /// ↑ / ↓: the previous or next entry.
    case up, down
    /// Home / End: the first or last entry.
    case first, last
    /// Page Up / Page Down: a page of entries back or forward.
    case pageUp, pageDown
}

/// A selected entry and where it is.
public struct ExplorerSelected: Equatable, Sendable {
    /// The entry's absolute path.
    public var path: String
    /// The entry.
    public var entry: ExplorerEntry
    /// Whether it is an expanded directory.
    public var isExpanded: Bool
}

extension ExplorerTree {
    /// Entries a page key moves over.
    static let pageSize = 10

    /// The rows that can be selected: entries, not notes.
    private var entryRows: [(row: ExplorerRow, entry: ExplorerEntry, isExpanded: Bool)] {
        rows.compactMap { row in
            guard case .entry(let entry, let isExpanded) = row.content else { return nil }
            return (row, entry, isExpanded)
        }
    }

    /// The selected entry, when it is shown.
    public var selectedEntry: ExplorerSelected? {
        guard let selection, let match = entryRows.first(where: { $0.row.path == selection }) else { return nil }
        return ExplorerSelected(path: match.row.path, entry: match.entry, isExpanded: match.isExpanded)
    }

    /// Selects an entry (a click) or nothing.
    public func select(_ path: String?) {
        selection = path
    }

    /// Moves the selection; with nothing selected (or the selection hidden), ↓ / Home / Page Down start
    /// at the first entry and ↑ / End / Page Up at the last.
    public func moveSelection(_ move: ExplorerSelectionMove) {
        let paths = entryRows.map(\.row.path)
        guard !paths.isEmpty else { return }
        guard let current = selection.flatMap({ paths.firstIndex(of: $0) }) else {
            switch move {
            case .down, .first, .pageDown: selection = paths.first
            case .up, .last, .pageUp: selection = paths.last
            }
            return
        }
        let target =
            switch move {
            case .up: current - 1
            case .down: current + 1
            case .first: 0
            case .last: paths.count - 1
            case .pageUp: current - Self.pageSize
            case .pageDown: current + Self.pageSize
            }
        selection = paths[min(max(target, 0), paths.count - 1)]
    }

    /// →: expands a collapsed directory; on an expanded one, moves to its first entry.
    public func expandOrEnter() {
        guard let selected = selectedEntry, selected.entry.isDirectory else { return }
        guard selected.isExpanded else {
            toggle(selected.path)
            return
        }
        let rows = entryRows
        guard let index = rows.firstIndex(where: { $0.row.path == selected.path }), index + 1 < rows.count,
            ExplorerPath.isWithin(rows[index + 1].row.path, selected.path)
        else { return }
        selection = rows[index + 1].row.path
    }

    /// ←: collapses an expanded directory; otherwise moves to the directory the entry is in (not above
    /// the root).
    public func collapseOrParent() {
        guard let selected = selectedEntry else { return }
        if selected.isExpanded {
            toggle(selected.path)
            return
        }
        let parent = ExplorerPath.parent(selected.path)
        if entryRows.contains(where: { $0.row.path == parent }) { selection = parent }
    }

    /// ⏎ / space on a directory: expands or collapses it. Returns the selected file instead, for the
    /// caller to open.
    @discardableResult
    public func activateSelection() -> ExplorerSelected? {
        guard let selected = selectedEntry else { return nil }
        guard selected.entry.isDirectory else { return selected }
        toggle(selected.path)
        return nil
    }
}
