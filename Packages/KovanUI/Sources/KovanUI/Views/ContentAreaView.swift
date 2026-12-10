import AppKit
import SwiftUI

/// The centre of the window: tab strip, then the editor in front (design §15.9) or the pane header and
/// terminal of the active session — or, when the group is split, two tabs side by side or one above the
/// other (design §15.4).
public struct ContentAreaView: View {
    @Environment(AppModel.self) private var model

    /// Creates the content area.
    public init() {}

    /// The view hierarchy.
    public var body: some View {
        VStack(spacing: 0) {
            TabStripView()
            if let split = model.visibleSplit {
                SplitPanesView(split: split)
            } else if let editor = model.editors.activeDocument {
                EditorPaneView(document: editor)
                    .id(editor.id)
            } else if let session = model.sessions.activeSession {
                TerminalPaneView(session: session)
            } else {
                EmptyStateView()
            }
        }
        .background(KovanColor.surfaceGround)
        .overlay(alignment: .top) { ErrorBannerView() }
    }
}

/// A terminal tab: its header, the terminal and the notice under it.
private struct TerminalPaneView: View {
    let session: SessionRuntime
    var takesFocus = true
    var density = PaneHeaderView.Density.regular
    var onClick: (@MainActor () -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            PaneHeaderView(session: session, density: density)
                // In a split a click on the header focuses its pane too (its controls keep working).
                .simultaneousGesture(TapGesture().onEnded { onClick?() })
            TerminalHostView(session: session, takesFocus: takesFocus, onClick: onClick)
                .id(session.id)
                .background(KovanColor.surfaceGround)
            SessionNoticeView(session: session)
        }
    }
}

/// The two panes of a split with the divider between them.
private struct SplitPanesView: View {
    @Environment(AppModel.self) private var model
    let split: TabSplit
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geometry in
            let sideBySide = split.axis == .sideBySide
            let length = max((sideBySide ? geometry.size.width : geometry.size.height) - 1, 1)
            let firstLength = (length * split.ratio).rounded()
            let secondLength = length - firstLength
            let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            // Each pane gets exactly its share and draws nothing outside it.
            let firstWidth = sideBySide ? firstLength : geometry.size.width
            let secondWidth = sideBySide ? secondLength : geometry.size.width
            layout {
                pane(split.first, isFocused: !split.focusesSecond, width: firstWidth)
                    .frame(
                        width: sideBySide ? firstLength : nil, height: sideBySide ? nil : firstLength
                    )
                    .clipped()
                SplitDivider(axis: split.axis) { translation in
                    let start = dragStart ?? split.ratio
                    if dragStart == nil { dragStart = start }
                    model.setSplitRatio(start + translation / length)
                } onEnd: {
                    dragStart = nil
                }
                pane(split.second, isFocused: split.focusesSecond, width: secondWidth)
                    .frame(
                        width: sideBySide ? secondLength : nil, height: sideBySide ? nil : secondLength
                    )
                    .clipped()
            }
        }
    }

    @ViewBuilder
    private func pane(_ tab: TabRef, isFocused: Bool, width: CGFloat) -> some View {
        let focus: @MainActor () -> Void = { [model] in
            if model.frontTab != tab { model.focus(tab) }
        }
        Group {
            switch tab {
            case .session(let id):
                if let session = model.sessions.sessions[id] {
                    TerminalPaneView(
                        session: session, takesFocus: isFocused, density: PaneHeaderView.Density(width: width),
                        onClick: focus)
                }
            case .editor(let id):
                if let document = model.editors.documents[id] {
                    EditorPaneView(document: document, onClick: focus)
                        .id(document.id)
                        .onAppear { model.editors.present(document.id) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            // The focused pane: a honey line along its top edge.
            (isFocused ? KovanColor.honey : .clear).frame(height: 2).allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isFocused ? [.isSelected] : [])
    }
}

/// The 1-point line between the panes of a split; a 9-point band around it moves it.
private struct SplitDivider: View {
    let axis: SplitAxis
    let onDrag: (Double) -> Void
    let onEnd: () -> Void
    @State private var hovering = false

    var body: some View {
        let sideBySide = axis == .sideBySide
        (hovering ? KovanColor.lineStrong : KovanColor.line)
            .frame(width: sideBySide ? 1 : nil, height: sideBySide ? nil : 1)
            .overlay {
                Color.clear
                    .frame(width: sideBySide ? 9 : nil, height: sideBySide ? nil : 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        hovering = inside
                        let cursor: NSCursor = sideBySide ? .resizeLeftRight : .resizeUpDown
                        if inside { cursor.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                onDrag(sideBySide ? value.translation.width : value.translation.height)
                            }
                            .onEnded { _ in onEnd() }
                    )
            }
            .zIndex(1)
            .accessibilityHidden(true)
    }
}

/// Shown when no session is open.
private struct EmptyStateView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            // Clear space of a quarter of the mark's width on every side.
            LogoMark().frame(width: 44, height: 44).padding(11)
            Text(kv: "empty.title")
                .kovanText(.title)
                .foregroundStyle(KovanColor.inkStrong)
            Text(kv: "empty.hint")
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkMuted)
            Button {
                model.newShellTab()
            } label: {
                HStack(spacing: KovanSpace.s2) {
                    IconView(.shell, size: 14)
                    Text(kv: "empty.newShell")
                    ButtonKbd(text: "⌘⇧T")
                }
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
