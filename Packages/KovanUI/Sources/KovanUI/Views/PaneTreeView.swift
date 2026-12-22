import AppKit
import KovanCore
import SwiftUI

/// The panes of the group on screen (design §15.4): the tree of its layout, or the focused pane alone
/// while it is zoomed.
struct PaneTreeView: View {
    let layout: PaneLayout

    var body: some View {
        if layout.isZoomed {
            // Alone on screen: nothing to tell apart, so no focus line.
            PaneView(tab: layout.focused, isFocused: true, marksFocus: false)
        } else {
            PaneNodeView(node: layout.root, path: [], focused: layout.focused)
        }
    }
}

/// One node of the tree: a pane, or two nodes with a divider between them.
private struct PaneNodeView: View {
    let node: PaneNode<TabRef>
    /// The way from the root to this node; a divider reports its split with it.
    let path: [PaneSide]
    let focused: TabRef

    var body: some View {
        switch node {
        case .leaf(let tab):
            PaneView(tab: tab, isFocused: tab == focused)
        case .split(let axis, let ratio, let first, let second):
            PaneSplitView(axis: axis, ratio: ratio, first: first, second: second, path: path, focused: focused)
        }
    }
}

/// The two parts of a split with the divider between them.
private struct PaneSplitView: View {
    @Environment(AppModel.self) private var model
    let axis: SplitAxis
    let ratio: Double
    let first: PaneNode<TabRef>
    let second: PaneNode<TabRef>
    let path: [PaneSide]
    let focused: TabRef
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geometry in
            let sideBySide = axis == .sideBySide
            let length = max((sideBySide ? geometry.size.width : geometry.size.height) - 1, 1)
            let firstLength = (length * ratio).rounded()
            let secondLength = length - firstLength
            let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            // Each part gets exactly its share and draws nothing outside it.
            layout {
                PaneNodeView(node: first, path: path + [.first], focused: focused)
                    .frame(width: sideBySide ? firstLength : nil, height: sideBySide ? nil : firstLength)
                    .clipped()
                SplitDivider(axis: axis) { translation in
                    let start = dragStart ?? ratio
                    if dragStart == nil { dragStart = start }
                    model.setPaneRatio(start + translation / length, at: path)
                } onEnd: {
                    dragStart = nil
                } onStep: { step in
                    model.setPaneRatio(ratio + step, at: path)
                }
                .accessibilityValue(Text(verbatim: ratio.formatted(.percent.precision(.fractionLength(0)))))
                PaneNodeView(node: second, path: path + [.second], focused: focused)
                    .frame(width: sideBySide ? secondLength : nil, height: sideBySide ? nil : secondLength)
                    .clipped()
            }
        }
    }
}

/// One pane: what its tab shows. A kind of content the panes learn later is one more case here.
private struct PaneView: View {
    @Environment(AppModel.self) private var model
    let tab: TabRef
    let isFocused: Bool
    /// Whether the focused pane is marked; off while it is the only one on screen.
    var marksFocus = true

    var body: some View {
        GeometryReader { geometry in
            content(width: geometry.size.width)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .top) {
            // The focused pane: a honey line along its top edge.
            (isFocused && marksFocus ? KovanColor.honeyInk : .clear).frame(height: 2).allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isFocused && marksFocus ? [.isSelected] : [])
    }

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        let focus: @MainActor () -> Void = { [model] in
            if model.frontTab != tab { model.focus(tab) }
        }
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
        case .changes(let id):
            if let pane = model.changes.panes[id] {
                ChangesPaneView(pane: pane, onClick: focus).id(pane.id)
            }
        case .browser(let id):
            if let page = model.browser.pages[id] {
                BrowserPaneView(page: page, onClick: focus).id(page.id)
            }
        case .device(let id):
            if let screen = model.devices.screens.screens[id] {
                DevicePaneView(screen: screen, onClick: focus).id(screen.id)
            }
        }
    }
}

/// The 1-point line between the parts of a split; a 9-point band around it moves it.
private struct SplitDivider: View {
    let axis: SplitAxis
    let onDrag: (Double) -> Void
    let onEnd: () -> Void
    /// Moves the line by a share of the split: the arrow keys and VoiceOver's increment and decrement.
    let onStep: (Double) -> Void
    @State private var hovering = false
    @FocusState private var isFocused: Bool

    private static let step = 0.05

    var body: some View {
        let sideBySide = axis == .sideBySide
        (isFocused ? KovanColor.focusRing : (hovering ? KovanColor.lineStrong : KovanColor.line))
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
            // Only the keyboard focuses it (with "Keyboard navigation" on): a drag leaves the keys in the terminal.
            .focusable(interactions: .activate)
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: sideBySide ? [.leftArrow, .rightArrow] : [.upArrow, .downArrow]) { press in
                onStep(press.key == .leftArrow || press.key == .upArrow ? -Self.step : Self.step)
                return .handled
            }
            .accessibilityElement()
            .accessibilityLabel(Text(kv: "a11y.paneDivider"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onStep(Self.step)
                case .decrement: onStep(-Self.step)
                @unknown default: break
                }
            }
    }
}
