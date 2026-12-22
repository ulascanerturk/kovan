import AppKit
import SwiftUI

/// The centre of the window: tab strip, then the editor in front (design §15.9) or the pane header and
/// terminal of the active session — or, when the group is split, the panes of its layout (design §15.4).
public struct ContentAreaView: View {
    @Environment(AppModel.self) private var model

    /// Creates the content area.
    public init() {}

    /// The view hierarchy.
    public var body: some View {
        VStack(spacing: 0) {
            TabStripView()
            if let layout = model.visibleLayout {
                PaneTreeView(layout: layout)
            } else if let editor = model.editors.activeDocument {
                EditorPaneView(document: editor)
                    .id(editor.id)
            } else if let pane = model.changes.activePane {
                ChangesPaneView(pane: pane)
                    .id(pane.id)
            } else if let page = model.browser.activePage {
                BrowserPaneView(page: page)
                    .id(page.id)
            } else if let screen = model.devices.screens.activeScreen {
                DevicePaneView(screen: screen)
                    .id(screen.id)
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
struct TerminalPaneView: View {
    let session: SessionRuntime
    var takesFocus = true
    var density = PaneHeaderView.Density.regular
    var onClick: (@MainActor () -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            PaneHeaderView(session: session, density: density)
                // In a split a click on the header focuses its pane too (its controls keep working).
                .simultaneousGesture(TapGesture().onEnded { onClick?() })
            TerminalHostView(
                session: session, title: session.meta.title, takesFocus: takesFocus, onClick: onClick
            )
            .id(session.id)
            .background(KovanColor.surfaceGround)
            SessionNoticeView(session: session)
        }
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
