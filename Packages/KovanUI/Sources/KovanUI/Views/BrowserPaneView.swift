import AppKit
import KovanCore
import SwiftUI

/// The browser of a session (design §15.12): a header with the history buttons and the address, the row of
/// its pages when there are several, then the page — or what stands in for it while there is none.
struct BrowserPaneView: View {
    @Environment(AppModel.self) private var model
    let page: BrowserPage
    /// Called when a click lands on the pane (a pane of a layout gets the focus with it).
    var onClick: (@MainActor () -> Void)?
    /// What the address field says; the page's address unless the user is typing.
    @State private var address = ""
    /// Whether the last address typed was refused: no web address.
    @State private var isRefused = false
    @FocusState private var isEditingAddress: Bool
    /// The width of the pane; a narrow one keeps the room for the address.
    @State private var width: CGFloat = 0
    /// Below this width the header says "an agent is driving" with its dot only.
    private static let compactWidth: CGFloat = 560

    var body: some View {
        VStack(spacing: 0) {
            header
            if let group = model.browser.tabs[page.session], hasRow {
                BrowserPageRow(pages: group.pages, shownID: group.shownID, session: page.session)
            }
            if isRefused { note(Strings.text("browser.address.invalid"), isWarning: true) }
            content
        }
        .background(KovanColor.surfaceGround)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { onClick?() })
        .onAppear {
            showPageAddress()
            if page.wantsAddress {
                page.wantsAddress = false
                isEditingAddress = true
            }
        }
        .onChange(of: page.url) { if !isEditingAddress { showPageAddress() } }
        .onChange(of: isEditingAddress) { if !isEditingAddress, !isRefused { showPageAddress() } }
    }

    /// Whether the row of pages is there; its own "+" then takes the place of the header's.
    private var hasRow: Bool { (model.browser.tabs[page.session]?.pages.count ?? 0) > 1 }

    // MARK: Header

    private var header: some View {
        HStack(spacing: KovanSpace.s2) {
            iconButton(.chevronRight, "browser.back", flipped: true, isEnabled: page.canGoBack) {
                model.browser.goBack(page)
            }
            iconButton(.chevronRight, "browser.forward", isEnabled: page.canGoForward) {
                model.browser.goForward(page)
            }
            if page.isLoading {
                iconButton(.close, "browser.stop") { model.browser.stopLoading(page) }
            } else {
                iconButton(.restart, "browser.reload", isEnabled: page.url != nil) { model.browser.reload(page) }
            }
            addressField
            if page.isDriven { drivenMark }
            iconButton(.external, "browser.openExternally", isEnabled: page.url != nil) {
                model.browser.openInDefaultBrowser(page)
            }
            if !hasRow {
                iconButton(.plus, "browser.page.new") { model.newBrowserPage(in: page.session) }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: KovanMetrics.paneHeaderHeight)
        .overlay(alignment: .bottom) {
            // The line under the header fills with honey while a page loads.
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    KovanColor.lineSubtle
                    if page.isLoading {
                        KovanColor.honeyInk.frame(width: geometry.size.width * max(0.05, min(page.progress, 1)))
                    }
                }
            }
            .frame(height: page.isLoading ? 2 : 1)
            .accessibilityHidden(true)
        }
    }

    private var addressField: some View {
        TextField("", text: $address, prompt: Text(kv: "browser.address.placeholder"))
            .textFieldStyle(.plain)
            .font(KovanFont.mono(12.5))
            .foregroundStyle(KovanColor.inkStrong)
            .focused($isEditingAddress)
            .onSubmit(submitAddress)
            .onChange(of: address) { if isRefused { isRefused = false } }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .frame(maxWidth: .infinity)
            .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))
            .overlay {
                RoundedRectangle(cornerRadius: KovanRadius.md)
                    .stroke(isRefused ? KovanColor.statusFailed : KovanColor.line, lineWidth: 1)
            }
            .accessibilityLabel(Text(kv: "browser.address.label"))
    }

    /// Shown while a process of the session reads or drives the page with `kovan browser` (ADR-0029).
    private var drivenMark: some View {
        HStack(spacing: 6) {
            Circle().fill(KovanColor.honeyInk).frame(width: 7, height: 7)
            if width >= Self.compactWidth {
                Text(kv: "browser.driven").font(KovanFont.interface(12)).lineLimit(1).fixedSize()
            }
        }
        .foregroundStyle(KovanColor.inkSecondary)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(KovanColor.surfaceTile, in: Capsule())
        .help(Text(kv: "browser.driven.help"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(kv: "browser.driven"))
    }

    private func iconButton(
        _ icon: KovanIcon, _ labelKey: String, flipped: Bool = false, isEnabled: Bool = true,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            IconView(icon).scaleEffect(x: flipped ? -1 : 1)
        }
        .buttonStyle(KovanIconButtonStyle(kind: .secondary, size: .lg))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .help(Text(kv: labelKey))
        .accessibilityLabel(Text(kv: labelKey))
    }

    // MARK: Notes

    private func note(_ text: String, isWarning: Bool) -> some View {
        Text(verbatim: text)
            .font(KovanFont.interface(12))
            .foregroundStyle(isWarning ? KovanColor.statusFailed : KovanColor.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .background(KovanColor.surfaceChrome)
            .overlay(alignment: .bottom) { KovanColor.lineSubtle.frame(height: 1) }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let failure = page.failure {
            failureView(failure)
        } else if page.url == nil {
            emptyView
        } else {
            BrowserHostView(display: model.browser.display(for: page), onClick: onClick)
        }
    }

    private var emptyView: some View {
        let ports = model.sessions.sessions[page.session]?.context.ports ?? []
        return VStack(spacing: 10) {
            IconView(.review, size: 22).foregroundStyle(KovanColor.inkMuted)
            Text(kv: "browser.empty.title").kovanText(.title).foregroundStyle(KovanColor.inkStrong)
            Text(kv: "browser.empty.hint")
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !ports.isEmpty {
                HStack(spacing: KovanSpace.s2) {
                    ForEach(ports.prefix(4), id: \.self) { port in
                        Button {
                            model.browser.load(BrowserAddress.url(forPort: port), in: page)
                        } label: {
                            Text(verbatim: "localhost:\(port)").font(KovanFont.mono(12))
                        }
                        .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failureView(_ failure: BrowserFailure) -> some View {
        let title: String
        let detail: String
        switch failure {
        case .unreachable(let url):
            title = "browser.error.unreachable.title"
            detail = Strings.format("browser.error.unreachable.detail", BrowserAddress.hostLabel(url))
        case .failed(_, let message):
            title = "browser.error.failed.title"
            detail = message
        }
        return VStack(spacing: 10) {
            IconView(.shieldAlert, size: 22).foregroundStyle(KovanColor.inkMuted)
            Text(kv: title).kovanText(.title).foregroundStyle(KovanColor.inkStrong)
            Text(verbatim: detail)
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                model.browser.reload(page)
            } label: {
                Text(kv: "browser.retry")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Address

    private func showPageAddress() {
        address = page.url.map(BrowserAddress.display) ?? ""
        isRefused = false
    }

    /// ⏎ in the address field: loads a port, an address of this Mac or a site; anything else is refused
    /// in place.
    private func submitAddress() {
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if model.browser.submit(address, in: page) {
            isEditingAddress = false
            model.browser.focus(page)
        } else {
            isRefused = true
        }
    }
}

/// Hosts the web view of a browser tab. Showing it does not take the keyboard; clicking it does.
private struct BrowserHostView: NSViewRepresentable {
    let display: any BrowserDisplaying
    /// Called when a click lands on the page (a split's pane gets the focus with it).
    var onClick: (@MainActor () -> Void)?

    func makeNSView(context: Context) -> EditorContainerView {
        EditorContainerView()
    }

    func updateNSView(_ container: EditorContainerView, context: Context) {
        container.onClick = onClick
        container.show(display.view)
    }
}
