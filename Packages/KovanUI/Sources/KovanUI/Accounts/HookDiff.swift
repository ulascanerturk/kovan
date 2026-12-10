import Foundation

/// One line of a text difference.
struct DiffLine: Equatable, Identifiable {
    enum Kind: Equatable {
        case context, added, removed
        /// A gap between two changed regions.
        case gap
    }

    let id: Int
    let kind: Kind
    let text: String
}

/// A readable line difference between two versions of a settings file, for the approval step of the
/// hook installation: changed lines with a little context, gaps elided.
enum HookDiff {
    /// The difference from `before` (nil when the file does not exist) to `after`.
    static func lines(before: String?, after: String, context: Int = 2) -> [DiffLine] {
        let old = before.map(split) ?? []
        let new = split(after)
        let raw = diff(old, new)
        let visible = visibleIndices(raw, context: context)
        var result: [DiffLine] = []
        var previous = -1
        for index in raw.indices where visible.contains(index) {
            if previous >= 0, index != previous + 1 {
                result.append(DiffLine(id: result.count, kind: .gap, text: "…"))
            }
            result.append(DiffLine(id: result.count, kind: raw[index].kind, text: raw[index].text))
            previous = index
        }
        return result
    }

    /// Whether the difference has any added or removed line.
    static func hasChanges(_ lines: [DiffLine]) -> Bool {
        lines.contains { $0.kind == .added || $0.kind == .removed }
    }

    private static func split(_ text: String) -> [String] {
        var parts = text.components(separatedBy: "\n")
        if parts.last == "" { parts.removeLast() }
        return parts
    }

    private struct Entry {
        let kind: DiffLine.Kind
        let text: String
    }

    /// Longest common subsequence over the lines; settings files are small. Past a size where the
    /// table would be large, the whole file is shown as replaced.
    private static func diff(_ old: [String], _ new: [String]) -> [Entry] {
        guard old.count * new.count <= 4_000_000 else {
            return old.map { Entry(kind: .removed, text: $0) } + new.map { Entry(kind: .added, text: $0) }
        }
        let rows = old.count + 1
        let columns = new.count + 1
        var table = [Int](repeating: 0, count: rows * columns)
        for oi in stride(from: old.count - 1, through: 0, by: -1) {
            for ni in stride(from: new.count - 1, through: 0, by: -1) {
                table[oi * columns + ni] =
                    old[oi] == new[ni]
                    ? table[(oi + 1) * columns + ni + 1] + 1
                    : max(table[(oi + 1) * columns + ni], table[oi * columns + ni + 1])
            }
        }
        var entries: [Entry] = []
        var oi = 0
        var ni = 0
        while oi < old.count, ni < new.count {
            if old[oi] == new[ni] {
                entries.append(Entry(kind: .context, text: old[oi]))
                oi += 1
                ni += 1
            } else if table[(oi + 1) * columns + ni] >= table[oi * columns + ni + 1] {
                entries.append(Entry(kind: .removed, text: old[oi]))
                oi += 1
            } else {
                entries.append(Entry(kind: .added, text: new[ni]))
                ni += 1
            }
        }
        while oi < old.count {
            entries.append(Entry(kind: .removed, text: old[oi]))
            oi += 1
        }
        while ni < new.count {
            entries.append(Entry(kind: .added, text: new[ni]))
            ni += 1
        }
        return entries
    }

    /// The entries to show: every change and `context` lines around it.
    private static func visibleIndices(_ entries: [Entry], context: Int) -> Set<Int> {
        var visible = Set<Int>()
        for (index, entry) in entries.enumerated() where entry.kind != .context {
            for neighbour in max(0, index - context)...min(entries.count - 1, index + context) {
                visible.insert(neighbour)
            }
        }
        return visible
    }
}
