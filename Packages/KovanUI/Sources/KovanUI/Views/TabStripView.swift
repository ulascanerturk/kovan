import KovanCore
import SwiftUI
import UniformTypeIdentifiers

/// The 40-point tab strip of the active group.
struct TabStripView: View {
    @Environment(AppModel.self) private var model
    @State private var drag = TabDragState()
    /// Whether the strip keeps the tab in front in view: from the moment it comes to the front until the
    /// user scrolls the strip.
    @State private var followsFront = true

    var body: some View {
        let group = model.activeGroup
        HStack(alignment: .bottom, spacing: 2) {
            if let group {
                ScrollViewReader { proxy in
                    FittingWidthLayout {
                        ScrollView(.horizontal, showsIndicators: false) {
                            tabs(of: group.id)
                                .background(HorizontalWheelScrolling { followsFront = false })
                                // A new tab grows once its shell reports a title, after it was scrolled to.
                                .onGeometryChange(for: CGFloat.self) {
                                    $0.size.width
                                } action: { _ in
                                    followFront(proxy)
                                }
                        }
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .scrollBounceBehavior(.basedOnSize)
                    }
                    // A tab chosen elsewhere (sidebar, ⌘1…9, palette) or just opened may lie outside the strip.
                    .onChange(of: model.frontTab, initial: true) {
                        followsFront = true
                        followFront(proxy)
                    }
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: { _ in
                        followFront(proxy)
                    }
                }

                Button {
                    model.newShellTab(in: group.id)
                } label: {
                    IconView(.plus)
                }
                .buttonStyle(KovanIconButtonStyle(kind: .ghost, size: .sm))
                .frame(maxHeight: .infinity, alignment: .center)
                .accessibilityLabel(Text(kv: "tabs.new"))
            }
            Spacer(minLength: 0)
            if model.isPaneZoomed {
                // The way back from a zoomed pane to the panes of the group.
                Button {
                    model.togglePaneZoom()
                } label: {
                    HStack(spacing: 6) {
                        IconView(.splitVertical, size: 14)
                        Text(kv: "tabs.zoomed")
                    }
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                .frame(maxHeight: .infinity, alignment: .center)
                .padding(.trailing, KovanSpace.s2)
                .help(Text(verbatim: Strings.text("tabs.unzoomPane") + " (⌘⇧⏎)"))
                .accessibilityLabel(Text(kv: "tabs.unzoomPane"))
            }
            if let group {
                HStack(spacing: 6) {
                    IconView(.folder, size: 14)
                    Text(verbatim: group.name).kovanText(.small).lineLimit(1)
                }
                .foregroundStyle(KovanColor.inkMuted)
                .frame(maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(.horizontal, KovanSpace.s3)
        .frame(height: KovanMetrics.tabStripHeight)
        .background(KovanColor.surfaceChrome)
        .overlay(alignment: .bottom) { KovanColor.line.frame(height: 1) }
    }

    /// Scrolls the tab in front into view, unless the user has scrolled the strip since it came there.
    private func followFront(_ proxy: ScrollViewProxy) {
        guard followsFront, let front = model.frontTab else { return }
        proxy.scrollTo(front)
    }

    /// The tabs of a group: its terminals, its files, then the views that belong to its terminals.
    private func tabs(of group: GroupID) -> some View {
        let sessions = model.sessions.sessions(in: group)
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(sessions) { session in
                TabButton(session: session, drag: drag).id(TabRef.session(session.id))
            }
            ForEach(model.editors.documents(in: group)) { document in
                EditorTabButton(document: document).id(TabRef.editor(document.id))
            }
            ForEach(sessions.filter { model.changes.panes[$0.id] != nil }) {
                SessionViewTabButton(session: $0, kind: .changes).id(TabRef.changes($0.id))
            }
            ForEach(sessions.filter { model.browser.pages[$0.id] != nil }) {
                SessionViewTabButton(session: $0, kind: .browser).id(TabRef.browser($0.id))
            }
            ForEach(sessions.filter { model.devices.screens.screens[$0.id] != nil }) {
                SessionViewTabButton(session: $0, kind: .device).id(TabRef.device($0.id))
            }
        }
    }
}

/// What a tab drag is doing: the tab being dragged and the tab it hovers over.
@MainActor
@Observable
final class TabDragState {
    /// The pasteboard type of a dragged tab.
    static let type = UTType(exportedAs: "app.kovan.tab")

    var dragging: SessionID?
    var target: SessionID?
}

/// Drops a dragged tab onto another tab of the same group: it takes that tab's place.
private struct TabDropDelegate: DropDelegate {
    let model: AppModel
    let session: SessionRuntime
    let drag: TabDragState

    func validateDrop(info: DropInfo) -> Bool {
        guard let dragging = drag.dragging, dragging != session.id else { return false }
        return model.sessions.sessions[dragging]?.meta.groupID == session.meta.groupID
    }

    func dropEntered(info: DropInfo) {
        drag.target = session.id
    }

    func dropExited(info: DropInfo) {
        if drag.target == session.id { drag.target = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            drag.dragging = nil
            drag.target = nil
        }
        guard let dragging = drag.dragging, dragging != session.id else { return false }
        let order = model.sessions.sessions(in: session.meta.groupID).map(\.id)
        guard let index = SidebarDropResolver.tabIndex(dropOnto: session.id, in: order) else { return false }
        return model.sessions.move(dragging, to: session.meta.groupID, at: index)
    }
}

private struct TabButton: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime
    let drag: TabDragState
    @State private var hovering = false

    var body: some View {
        let isActive = model.frontTab == .session(session.id)
        let isBeside = !isActive && model.isOnScreen(.session(session.id))
        let shape = UnevenRoundedRectangle(topLeadingRadius: KovanRadius.md, topTrailingRadius: KovanRadius.md)
        Button {
            model.sessions.focus(session.id)
        } label: {
            HStack(spacing: KovanSpace.s2) {
                IconView(KovanIcon(session.meta.purpose), size: 14)
                    .foregroundStyle(KovanColor.purpose(session.meta.purpose))
                Text(verbatim: session.meta.title).font(KovanFont.interface(12.5)).lineLimit(1)
                AccountBadge(model.accounts.account(session.meta.accountID))
                if let mark = AttentionMark(session) {
                    StatusGlyph(shape: mark.shape, size: 12)
                }
            }
            .padding(.horizontal, KovanSpace.s3)
            .frame(height: 33)
            .frame(maxWidth: 220)
            .tabLook(isActive: isActive, isBeside: isBeside, hovering: hovering, shape: shape)
            .kovanFocusRing(isInside: true)
        }
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .onHover { hovering = $0 }
        .contextMenu { SplitMenuItems(tab: .session(session.id)) }
        .overlay(alignment: dropEdge) {
            if drag.target == session.id, drag.dragging != nil, drag.dragging != session.id {
                KovanColor.inkStrong.frame(width: 2).padding(.vertical, 4)
            }
        }
        .onDrag {
            drag.dragging = session.id
            // A type of its own: text dragged from elsewhere is not a tab and must not move one.
            let provider = NSItemProvider()
            let payload = Data(session.id.raw.uuidString.utf8)
            let type = TabDragState.type.identifier
            provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .ownProcess) { completion in
                completion(payload, nil)
                return nil
            }
            return provider
        }
        .onDrop(of: [TabDragState.type], delegate: TabDropDelegate(model: model, session: session, drag: drag))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            SessionAccessibility.label(of: session, account: model.accounts.account(session.meta.accountID))
        )
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.sessions.focus(session.id) }
        .accessibilityAction(named: Text(kv: "session.close")) { model.requestClose(session.id) }
    }

    /// The edge the dragged tab lands next to: after this tab when it comes from the left, before otherwise.
    private var dropEdge: Alignment {
        let order = model.sessions.sessions(in: session.meta.groupID).map(\.id)
        guard let from = drag.dragging.flatMap({ order.firstIndex(of: $0) }),
            let here = order.firstIndex(of: session.id)
        else { return .leading }
        return from < here ? .trailing : .leading
    }
}

/// The tab of a file open in the editor (design §15.9): file icon, name, and a close button that shows
/// a dot while the file has unsaved changes.
private struct EditorTabButton: View {
    @Environment(AppModel.self) private var model
    let document: EditorDocument
    @State private var hovering = false
    @State private var hoveringClose = false

    var body: some View {
        let isActive = model.editors.activeEditorID == document.id
        let isBeside = !isActive && model.isOnScreen(.editor(document.id))
        let shape = UnevenRoundedRectangle(topLeadingRadius: KovanRadius.md, topTrailingRadius: KovanRadius.md)
        HStack(spacing: KovanSpace.s2) {
            TabTitleButton {
                model.editors.activate(document.id, focus: true)
            } label: {
                IconView(.code, size: 14)
                    .foregroundStyle(KovanColor.purpose(.code))
                Text(verbatim: document.title)
                    .font(KovanFont.interface(12.5))
                    .italic(document.phase != .ready)
                    .lineLimit(1)
            }
            closeButton(isActive: isActive)
        }
        .padding(.leading, KovanSpace.s3)
        .padding(.trailing, KovanSpace.s2)
        .frame(height: 33)
        .frame(maxWidth: 220)
        .tabLook(isActive: isActive, isBeside: isBeside, hovering: hovering, shape: shape)
        .onTapGesture { model.editors.activate(document.id, focus: true) }
        .contextMenu { SplitMenuItems(tab: .editor(document.id)) }
        .onHover { hovering = $0 }
        .kovanPointerCursor()
        .help(document.url.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: document.title))
        .accessibilityValue(document.isDirty ? Text(kv: "editor.unsaved") : Text(verbatim: ""))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.editors.activate(document.id, focus: true) }
        .accessibilityAction(named: Text(kv: "editor.tab.close")) { model.editors.requestClose(document.id) }
    }

    /// × on hover or in front; a dot instead while there are unsaved changes and the pointer is elsewhere.
    @ViewBuilder
    private func closeButton(isActive: Bool) -> some View {
        let showsDot = document.isDirty && !hoveringClose
        Button {
            model.editors.requestClose(document.id)
        } label: {
            ZStack {
                if showsDot {
                    Circle().fill(KovanColor.inkSecondary).frame(width: 7, height: 7)
                } else {
                    IconView(.close, size: 11)
                        .opacity(hovering || isActive || hoveringClose ? 1 : 0)
                }
            }
            .frame(width: 18, height: 18)
            .background(hoveringClose ? KovanColor.surfaceSelected : .clear, in: RoundedRectangle(cornerRadius: 4))
            .kovanFocusRing(radius: 4, isInside: true)
        }
        .buttonStyle(.plain)
        .onHover { hoveringClose = $0 }
        .accessibilityHidden(true)
    }
}

/// The tab of a view that belongs to a session — its changes (design §15.10) or its browser (design
/// §15.12): an icon, "Değişiklikler · <session>" or the page's title, and a close button on hover or in
/// front.
private struct SessionViewTabButton: View {
    /// What the tab shows of its session.
    enum Kind {
        case changes, browser, device

        func tab(of session: SessionID) -> TabRef {
            switch self {
            case .changes: .changes(session)
            case .browser: .browser(session)
            case .device: .device(session)
            }
        }

        var icon: KovanIcon {
            switch self {
            case .changes: .gitBranch
            case .browser: .review
            case .device: .play
            }
        }

        var closeKey: String {
            switch self {
            case .changes: "changes.tab.close"
            case .browser: "browser.tab.close"
            case .device: "device.tab.close"
            }
        }
    }

    @Environment(AppModel.self) private var model
    let session: SessionRuntime
    let kind: Kind
    @State private var hovering = false
    @State private var hoveringClose = false

    var body: some View {
        let tab = kind.tab(of: session.id)
        let isActive = model.frontTab == tab
        let isBeside = !isActive && model.isOnScreen(tab)
        let shape = UnevenRoundedRectangle(topLeadingRadius: KovanRadius.md, topTrailingRadius: KovanRadius.md)
        HStack(spacing: KovanSpace.s2) {
            TabTitleButton {
                model.focus(tab)
            } label: {
                IconView(kind.icon, size: 14)
                Text(verbatim: title).font(KovanFont.interface(12.5)).lineLimit(1)
            }
            Button {
                close()
            } label: {
                IconView(.close, size: 11)
                    .opacity(hovering || isActive || hoveringClose ? 1 : 0)
                    .frame(width: 18, height: 18)
                    .background(
                        hoveringClose ? KovanColor.surfaceSelected : .clear, in: RoundedRectangle(cornerRadius: 4)
                    )
                    .kovanFocusRing(radius: 4, isInside: true)
            }
            .buttonStyle(.plain)
            .onHover { hoveringClose = $0 }
            .accessibilityHidden(true)
        }
        .padding(.leading, KovanSpace.s3)
        .padding(.trailing, KovanSpace.s2)
        .frame(height: 33)
        .frame(maxWidth: 220)
        .tabLook(isActive: isActive, isBeside: isBeside, hovering: hovering, shape: shape)
        .onTapGesture { model.focus(tab) }
        .contextMenu { SplitMenuItems(tab: tab) }
        .onHover { hovering = $0 }
        .kovanPointerCursor()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.focus(tab) }
        .accessibilityAction(named: Text(kv: kind.closeKey)) { close() }
    }

    /// "Değişiklikler · <session>", or the page's title and — without one — "Tarayıcı · <session>".
    private var title: String {
        switch kind {
        case .changes:
            return Strings.format("changes.tab.title", session.meta.title)
        case .browser:
            let pageTitle = model.browser.pages[session.id]?.title ?? ""
            return pageTitle.isEmpty ? Strings.format("browser.tab.title", session.meta.title) : pageTitle
        case .device:
            return model.devices.screens.screens[session.id]?.name ?? session.meta.title
        }
    }

    private func close() {
        switch kind {
        case .changes: model.changes.close(session.id)
        case .browser: model.browser.close(session.id)
        case .device: model.devices.screens.close(session.id)
        }
    }
}

/// The icon and title of a tab that has a close button beside them: a button of its own, so that the keyboard
/// reaches the tab as well as its close button.
private struct TabTitleButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: KovanSpace.s2) { label }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .kovanFocusRing(radius: KovanRadius.sm, isInside: true)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// The look of a tab: in front (ground surface, outline open at the bottom), on screen beside the
    /// one in front in a split (ground surface at half strength, no outline), hovered, or at rest.
    fileprivate func tabLook(
        isActive: Bool, isBeside: Bool, hovering: Bool, shape: UnevenRoundedRectangle
    ) -> some View {
        let fill: Color =
            if isActive {
                KovanColor.surfaceGround
            } else if isBeside {
                KovanColor.surfaceGround.opacity(0.55)
            } else {
                hovering ? KovanColor.surfaceHover : .clear
            }
        return
            self
            .foregroundStyle(isActive ? KovanColor.inkStrong : (isBeside ? KovanColor.ink : KovanColor.inkSecondary))
            .background(fill, in: shape)
            .overlay {
                // Open at the bottom: the tab joins the content below it.
                if isActive { TabOutline().stroke(KovanColor.line, lineWidth: 1) }
            }
            .contentShape(shape)
    }
}

/// The pane entries of a tab's context menu: give it a pane beside the tab in front, or — for a tab
/// that has one — zoom its pane or close it.
private struct SplitMenuItems: View {
    @Environment(AppModel.self) private var model
    let tab: TabRef

    var body: some View {
        let hasPane = model.visibleLayout?.contains(tab) == true
        if hasPane {
            Button(Strings.text(model.isPaneZoomed ? "tabs.unzoomPane" : "tabs.zoomPane")) {
                model.togglePaneZoom(tab)
            }
            Button(Strings.text("tabs.closeSplit")) { model.closePane(tab) }
        } else {
            Button(Strings.text("tabs.openBeside")) { model.openBeside(tab) }
                .disabled(!model.canOpenBeside(tab))
        }
    }
}

/// Left, top and right edge of a tab with rounded top corners.
private struct TabOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let inset = rect.insetBy(dx: 0.5, dy: 0.5)
        var path = Path()
        path.move(to: CGPoint(x: inset.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: inset.minX, y: inset.minY + 8))
        path.addArc(
            center: CGPoint(x: inset.minX + 8, y: inset.minY + 8), radius: 8,
            startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: inset.maxX - 8, y: inset.minY))
        path.addArc(
            center: CGPoint(x: inset.maxX - 8, y: inset.minY + 8), radius: 8,
            startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: inset.maxX, y: rect.maxY))
        return path
    }
}
