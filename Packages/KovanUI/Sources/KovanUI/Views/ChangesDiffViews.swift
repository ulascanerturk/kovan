import KovanCore
import SwiftUI

/// The header of one changed file: fold mark, status letter, path, the mark of the session's own files,
/// added and removed line counts. A click folds or unfolds the file.
struct ChangedFileHeader: View {
    let file: ChangedFile
    let isOwn: Bool
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 8) {
                IconView(isExpanded ? .chevronDown : .chevronRight, size: 12)
                    .foregroundStyle(KovanColor.inkMuted)
                Text(verbatim: Self.letter(file.status))
                    .font(KovanFont.mono(11, .semibold))
                    .foregroundStyle(Self.color(file.status))
                    .frame(width: 14)
                    .accessibilityLabel(Text(kv: "changes.status.\(file.status.rawValue)"))
                Text(verbatim: file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
                    .font(KovanFont.mono(12))
                    .foregroundStyle(KovanColor.inkStrong)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if isOwn {
                    Text(kv: "changes.own.badge")
                        .font(KovanFont.interface(10.5, .medium))
                        .foregroundStyle(KovanColor.honeyInk)
                        .padding(.horizontal, 6)
                        .frame(height: 16)
                        .background(KovanColor.honeySoft, in: Capsule())
                        .fixedSize()
                }
                Spacer(minLength: 8)
                if file.additions > 0 {
                    Text(verbatim: "+\(file.additions)").foregroundStyle(KovanColor.diffAddInk)
                }
                if file.deletions > 0 {
                    Text(verbatim: "−\(file.deletions)").foregroundStyle(KovanColor.diffDelInk)
                }
            }
            .font(KovanFont.mono(11.5))
            .padding(.horizontal, 20)
            .frame(height: 30)
            .background(KovanColor.surfaceChrome)
            .overlay(alignment: .bottom) { KovanColor.lineSubtle.frame(height: 1) }
            .contentShape(Rectangle())
            .kovanFocusRing(radius: KovanRadius.sm, isInside: true)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Text(kv: isExpanded ? "a11y.expanded" : "a11y.collapsed"))
    }

    /// The one-letter mark of a status, as `git status` shows it.
    static func letter(_ status: ChangedFile.Status) -> String {
        switch status {
        case .added: "A"
        case .modified: "M"
        case .deleted: "D"
        case .renamed: "R"
        case .untracked: "U"
        }
    }

    static func color(_ status: ChangedFile.Status) -> Color {
        switch status {
        case .added, .untracked: KovanColor.diffAddInk
        case .deleted: KovanColor.diffDelInk
        case .modified, .renamed: KovanColor.inkSecondary
        }
    }
}

/// The range line of a hunk: where it is in both files and, when git found one, the heading above it.
struct ChangeHunkHeader: View {
    let hunk: ChangeHunk

    var body: some View {
        Text(
            verbatim: "@@ -\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount) @@ \(hunk.header)"
        )
        .font(KovanFont.mono(11.5))
        .foregroundStyle(KovanColor.inkMuted)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
        .background(KovanColor.surfaceTile)
    }
}

/// The look shared by the rows of both layouts.
enum ChangeRowStyle {
    static let font = KovanFont.mono(12)
    static let numberWidth: CGFloat = 44

    static func ink(_ kind: ChangeLine.Kind?) -> Color {
        switch kind {
        case .added: KovanColor.diffAddInk
        case .removed: KovanColor.diffDelInk
        case .context, nil: KovanColor.ink
        }
    }

    static func ground(_ kind: ChangeLine.Kind?) -> Color {
        switch kind {
        case .added: KovanColor.diffAddBg
        case .removed: KovanColor.diffDelBg
        case .context: .clear
        case nil: KovanColor.surfaceChrome
        }
    }

    /// The text as it is drawn: tabs as four spaces, an empty line as one space so that it keeps its height.
    static func display(_ text: String) -> String {
        text.isEmpty ? " " : text.replacingOccurrences(of: "\t", with: "    ")
    }

    static func number(_ value: Int?) -> some View {
        Text(verbatim: value.map(String.init) ?? "")
            .foregroundStyle(KovanColor.inkMuted)
            .frame(width: numberWidth, alignment: .trailing)
            .padding(.trailing, 8)
            .accessibilityHidden(true)
    }
}

/// One line of the unified layout: the comment "+", old number, new number, sign, text.
struct UnifiedRow: View {
    let line: ChangeLine
    /// Opens the comment field under the line; nil where comments cannot be left.
    var onComment: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            CommentGutter(isVisible: hovering, action: onComment)
            ChangeRowStyle.number(line.oldNumber)
            ChangeRowStyle.number(line.newNumber)
            Text(verbatim: line.kind == .added ? "+" : (line.kind == .removed ? "−" : " ")).frame(width: 14)
            Text(verbatim: ChangeRowStyle.display(line.text))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(ChangeRowStyle.font)
        .foregroundStyle(ChangeRowStyle.ink(line.kind))
        .padding(.trailing, 12)
        .padding(.vertical, 1)
        .background(ChangeRowStyle.ground(line.kind))
        .onHover { hovering = $0 }
    }
}

/// One row of the side-by-side layout: the old line on the left, the new one on the right; a side
/// without a line is blank.
struct SideBySideRow: View {
    let row: ChangesPresentation.SideRow
    /// Opens the comment field under a line of the row: the old one on the left, the new one on the right.
    var onComment: ((ChangeLine) -> Void)?
    @State private var hoveringOld = false
    @State private var hoveringNew = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            half(row.old, number: row.old?.oldNumber, isChange: row.old?.kind == .removed, hovering: hoveringOld)
                .onHover { hoveringOld = $0 }
            KovanColor.lineSubtle.frame(width: 1)
            half(row.new, number: row.new?.newNumber, isChange: row.new?.kind == .added, hovering: hoveringNew)
                .onHover { hoveringNew = $0 }
        }
        .font(ChangeRowStyle.font)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func half(_ line: ChangeLine?, number: Int?, isChange: Bool, hovering: Bool) -> some View {
        let kind: ChangeLine.Kind? = line.map { isChange ? $0.kind : .context }
        let action: (() -> Void)? = line.flatMap { line in onComment.map { comment in { comment(line) } } }
        return HStack(alignment: .top, spacing: 0) {
            CommentGutter(isVisible: hovering, action: action)
            ChangeRowStyle.number(number)
            Text(verbatim: ChangeRowStyle.display(line?.text ?? ""))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(ChangeRowStyle.ink(kind))
        .padding(.trailing, 8)
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ChangeRowStyle.ground(kind))
    }
}
