import SwiftUI

/// The 48-point title bar: app name and workspace, the ⌘K search button, split and "new agent".
/// The window's traffic lights sit in the reserved space at the leading edge. The empty area behaves like a
/// system title bar: it moves the window and a double click zooms it (``TitlebarDragArea``).
public struct TitlebarView: View {
    @Environment(AppModel.self) private var model

    /// Creates the title bar.
    public init() {}

    /// The view hierarchy.
    public var body: some View {
        HStack(spacing: KovanSpace.s4) {
            Color.clear.frame(width: 60)
            HStack(spacing: KovanSpace.s2) {
                KovanLockup(markHeight: 20)
                Text(verbatim: model.workspace.workspaceName)
                    .foregroundStyle(KovanColor.inkMuted)
                    .lineLimit(1)
            }
            .frame(width: 180, alignment: .leading)
            // Name and workspace are part of the bar's empty area: they move and zoom the window.
            .allowsHitTesting(false)

            Spacer(minLength: 0)
            searchButton
            Spacer(minLength: 0)

            HStack(spacing: KovanSpace.s2) {
                Button {
                } label: {
                    IconView(.splitVertical)
                }
                .buttonStyle(KovanIconButtonStyle(kind: .ghost))
                .accessibilityLabel(Text(kv: "titlebar.split"))
                .disabled(true)

                // The single honey primary of the window chrome.
                Button {
                    model.onOpenLauncher?()
                } label: {
                    HStack(spacing: KovanSpace.s2) {
                        IconView(.plus, size: 14)
                        Text(kv: "titlebar.newAgent")
                        ButtonKbd(text: "⌘T")
                    }
                }
                .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
            }
        }
        .font(KovanFont.interface(13))
        .padding(.horizontal, KovanSpace.s4)
        .frame(height: KovanMetrics.titlebarHeight)
        .background {
            // Behind the controls: a drag moves the window, a double click zooms it.
            TitlebarDragArea().background(KovanColor.surfaceChrome)
        }
        .overlay(alignment: .bottom) { KovanColor.line.frame(height: 1).allowsHitTesting(false) }
    }

    private var searchButton: some View {
        Button {
            model.onOpenPalette?()
        } label: {
            HStack(spacing: 10) {
                IconView(.search).foregroundStyle(KovanColor.inkSecondary)
                Text(kv: "titlebar.search.placeholder")
                    .foregroundStyle(KovanColor.inkMuted)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Kbd(text: "⌘K")
            }
            .padding(.leading, KovanSpace.s3)
            .padding(.trailing, KovanSpace.s2)
            .fieldStyle()
            .frame(maxWidth: 480)
            .contentShape(RoundedRectangle(cornerRadius: KovanRadius.md))
            .kovanFocusRing()
        }
        .buttonStyle(.plain)
        .kovanPointerCursor()
    }
}
