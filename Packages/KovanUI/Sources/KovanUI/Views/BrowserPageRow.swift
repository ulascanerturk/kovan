import KovanCore
import SwiftUI

/// The pages of a session's browser, side by side under its header (design §15.12, ADR-0039). Shown while
/// there is more than one.
struct BrowserPageRow: View {
    @Environment(AppModel.self) private var model
    let pages: [BrowserPage]
    let shownID: BrowserPageID?
    let session: SessionID

    var body: some View {
        HStack(spacing: 4) {
            row
            Button {
                model.newBrowserPage(in: session)
            } label: {
                IconView(.plus, size: 13)
            }
            .buttonStyle(KovanIconButtonStyle(kind: .ghost, size: .sm))
            .disabled(!model.browser.hasRoom(session))
            .opacity(model.browser.hasRoom(session) ? 1 : 0.45)
            .help(Text(kv: "browser.page.new"))
            .accessibilityLabel(Text(kv: "browser.page.new"))
        }
        .padding(.trailing, KovanSpace.s3)
        .frame(height: 36)
        .background(KovanColor.surfaceChrome)
        .overlay(alignment: .bottom) { KovanColor.lineSubtle.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(kv: "browser.pages.label"))
    }

    private var row: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(pages) { page in
                        BrowserPageButton(page: page, isShown: page.id == shownID).id(page.id)
                    }
                }
                .padding(.leading, 20)
            }
            .onAppear { proxy.scrollTo(shownID) }
            .onChange(of: shownID) { proxy.scrollTo(shownID) }
        }
    }
}

/// One page of the row: a dot while an agent drives it, its title and a close button.
private struct BrowserPageButton: View {
    @Environment(AppModel.self) private var model
    let page: BrowserPage
    let isShown: Bool
    @State private var hovering = false
    @State private var hoveringClose = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                model.browser.show(page)
            } label: {
                HStack(spacing: 6) {
                    if page.isDriven {
                        Circle().fill(KovanColor.honeyInk).frame(width: 6, height: 6)
                    }
                    Text(verbatim: title)
                        .font(KovanFont.interface(12))
                        .foregroundStyle(isShown ? KovanColor.inkStrong : KovanColor.inkSecondary)
                        .lineLimit(1)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .kovanFocusRing(radius: KovanRadius.sm, isInside: true)
            Button {
                model.browser.closePage(page)
            } label: {
                IconView(.close, size: 10)
                    .foregroundStyle(KovanColor.inkMuted)
                    .opacity(hovering || isShown ? 1 : 0)
                    .frame(width: 16, height: 16)
                    .background(
                        hoveringClose ? KovanColor.surfaceSelected : .clear, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .onHover { hoveringClose = $0 }
            .accessibilityHidden(true)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 26)
        .frame(maxWidth: 180)
        .background(
            isShown ? KovanColor.surfaceTile : (hovering ? KovanColor.surfaceSelected.opacity(0.5) : .clear),
            in: RoundedRectangle(cornerRadius: KovanRadius.sm)
        )
        .onHover { hovering = $0 }
        .kovanPointerCursor()
        .help(Text(verbatim: page.url.map(BrowserAddress.display) ?? title))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: page.isDriven ? Strings.text("browser.driven") : ""))
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.browser.show(page) }
        .accessibilityAction(named: Text(kv: "browser.page.close")) { model.browser.closePage(page) }
    }

    /// The page's title, else its place, else "Yeni sayfa".
    private var title: String {
        if !page.title.isEmpty { return page.title }
        return page.url.map(BrowserAddress.hostLabel) ?? Strings.text("browser.page.empty")
    }
}
