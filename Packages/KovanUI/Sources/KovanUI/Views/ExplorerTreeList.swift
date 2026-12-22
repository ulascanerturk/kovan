import KovanCore
import KovanTerminal
import SwiftUI

/// The rows of the explorer as a keyboard-focusable list: ↑ ↓ move, → expands or enters, ← collapses or
/// goes to the parent, ⏎ / space open a folder or a local file, Home / End and Page Up / Down jump, esc
/// gives the keyboard back to the terminal. A click on a row focuses the list; the selection stays in
/// view.
struct ExplorerTreeList: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime
    @FocusState private var isFocused: Bool

    private static let keys: Set<KeyEquivalent> = [
        .upArrow, .downArrow, .leftArrow, .rightArrow, .home, .end, .pageUp, .pageDown, .return, .space, .escape,
    ]

    var body: some View {
        let tree = session.explorer
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(tree.rows) { row in
                        ExplorerRowView(session: session, row: row, isListFocused: isFocused) { isFocused = true }
                    }
                }
                .padding(.vertical, KovanSpace.s1)
            }
            .onChange(of: tree.selection) { _, selection in
                guard let selection else { return }
                proxy.scrollTo(selection)
            }
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: Self.keys) { press in
            handle(press.key) ? .handled : .ignored
        }
    }

    /// Applies one key; false leaves it to the window.
    private func handle(_ key: KeyEquivalent) -> Bool {
        let tree = session.explorer
        switch key {
        case .upArrow: tree.moveSelection(.up)
        case .downArrow: tree.moveSelection(.down)
        case .home: tree.moveSelection(.first)
        case .end: tree.moveSelection(.last)
        case .pageUp: tree.moveSelection(.pageUp)
        case .pageDown: tree.moveSelection(.pageDown)
        case .rightArrow: tree.expandOrEnter()
        case .leftArrow: tree.collapseOrParent()
        case .return, .space:
            if let file = tree.activateSelection(), !session.explorerLocation.isRemote {
                model.openInEditor(file.path, from: session.id, focus: true)
            }
        case .escape:
            if model.editors.activeEditorID != nil {
                model.editors.focusActive()
            } else {
                let view = session.surface.view
                view.window?.makeFirstResponder(view)
            }
        default:
            return false
        }
        return true
    }
}

/// One line of the tree.
struct ExplorerRowView: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime
    let row: ExplorerRow
    /// Whether the list has the keyboard; the selected row then carries an outline.
    let isListFocused: Bool
    /// Gives the list the keyboard (a click on a row).
    let focusList: () -> Void
    @State private var hovering = false

    private static let indent: CGFloat = 12
    private static let leading: CGFloat = 10

    var body: some View {
        switch row.content {
        case .entry(let entry, let isExpanded):
            entryLine(entry, isExpanded: isExpanded)
        case .loading:
            note(Text(kv: "explorer.loading"))
        case .failure(let error):
            note(Text(verbatim: error.explorerMessage))
        case .empty:
            note(Text(kv: "explorer.empty"))
        case .truncated:
            note(Text(verbatim: Strings.format("explorer.truncated", ExplorerLimits.maximumEntries)))
        }
    }

    private func entryLine(_ entry: ExplorerEntry, isExpanded: Bool) -> some View {
        let isSelected = session.explorer.selection == row.path
        let shape = RoundedRectangle(cornerRadius: KovanRadius.sm)
        return HStack(spacing: 5) {
            Group {
                if entry.isDirectory {
                    IconView(isExpanded ? .chevronDown : .chevronRight, size: 10, lineWidth: IconView.arrowLineWidth)
                } else {
                    Color.clear
                }
            }
            .frame(width: 10)
            .foregroundStyle(KovanColor.inkMuted)
            IconView(entry.isDirectory ? .folder : .docs, size: 14)
                .foregroundStyle(entry.isDirectory ? KovanColor.honeyInk : KovanColor.inkMuted)
            Text(verbatim: entry.name.explorerDisplayText)
                .font(KovanFont.interface(12.5))
                .italic(entry.kind == .symlink)
                .foregroundStyle(entry.isHidden ? KovanColor.inkSecondary : KovanColor.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.leading, Self.leading + CGFloat(row.depth) * Self.indent)
        .padding(.trailing, KovanSpace.s2)
        .frame(height: 24)
        .background(isSelected ? KovanColor.surfaceSelected : (hovering ? KovanColor.surfaceHover : .clear), in: shape)
        .overlay { if isSelected, isListFocused { shape.strokeBorder(KovanColor.lineSelected, lineWidth: 1) } }
        .padding(.horizontal, KovanSpace.s1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(primaryGesture(entry))
        .contextMenu { menu(entry) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: entry.name.explorerDisplayText))
        .accessibilityValue(
            Text(
                kv: entry.isDirectory
                    ? (isExpanded ? "explorer.a11y.folderOpen" : "explorer.a11y.folder") : "explorer.a11y.file")
        )
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { activate(entry) }
    }

    /// A folder opens or closes on a single click. A local file opens in an editor tab on a single click,
    /// the list keeping the keyboard; a double click gives the editor the keyboard (design §15.9).
    private func primaryGesture(_ entry: ExplorerEntry) -> some Gesture {
        TapGesture(count: 2)
            .onEnded {
                guard !entry.isDirectory else { return }
                activate(entry, focusEditor: true)
            }
            .exclusively(
                before: TapGesture().onEnded {
                    activate(entry, focusEditor: false)
                })
    }

    private func activate(_ entry: ExplorerEntry, focusEditor: Bool = true) {
        session.explorer.select(row.path)
        if !focusEditor || entry.isDirectory { focusList() }
        if entry.isDirectory {
            session.explorer.toggle(row.path)
        } else if !session.explorerLocation.isRemote {
            model.openInEditor(row.path, from: session.id, focus: focusEditor)
        }
    }

    @ViewBuilder
    private func menu(_ entry: ExplorerEntry) -> some View {
        let isLocal = !session.explorerLocation.isRemote
        Button {
            model.copyPath(row.path, of: session.id)
        } label: {
            Text(kv: "explorer.menu.copyPath")
        }
        Button {
            model.insertPath(row.path, into: session.id)
        } label: {
            Text(kv: "explorer.menu.insertPath")
        }
        .disabled(session.process == nil)
        if isLocal {
            Divider()
            if !entry.isDirectory {
                Button {
                    model.openInEditor(row.path, from: session.id, focus: true)
                } label: {
                    Text(kv: "explorer.menu.openInEditor")
                }
                Button {
                    model.openLocalFile(row.path)
                } label: {
                    Text(kv: "explorer.menu.open")
                }
            }
            Button {
                model.revealInFinder(row.path)
            } label: {
                Text(kv: "explorer.menu.reveal")
            }
        }
    }

    private func note(_ text: Text) -> some View {
        text
            .font(KovanFont.interface(11.5))
            .foregroundStyle(KovanColor.inkMuted)
            .lineLimit(2)
            .padding(.leading, Self.leading + 15 + CGFloat(row.depth) * Self.indent)
            .padding(.trailing, KovanSpace.s2)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
    }
}
