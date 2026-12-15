import AppKit
import KovanCore
import SwiftUI

/// The device tab of a session (design §15.15): a header with the device's name and its three keys,
/// then the device's screen — or what stands in for it while there is none.
struct DevicePaneView: View {
    @Environment(AppModel.self) private var model
    let screen: DeviceScreen
    /// Called when a click lands on the pane (a pane of a layout gets the focus with it).
    var onClick: (@MainActor () -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            header
            content
        }
        .background(KovanColor.surfaceGround)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { onClick?() })
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: KovanSpace.s2) {
            IconView(.play, size: 14).foregroundStyle(KovanColor.inkSecondary)
            Text(verbatim: screen.name)
                .font(KovanFont.interface(12.5, .medium))
                .foregroundStyle(KovanColor.inkStrong)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(kv: statusKey)
                .font(KovanFont.interface(11.5))
                .foregroundStyle(screen.phase == .ended ? KovanColor.statusFailed : KovanColor.inkMuted)
                .lineLimit(1)
            Spacer(minLength: KovanSpace.s2)
            keyButton("device.key.back", .back)
            keyButton("device.key.home", .home)
            keyButton("device.key.recents", .recents)
        }
        .padding(.horizontal, 20)
        .frame(height: KovanMetrics.paneHeaderHeight)
        .overlay(alignment: .bottom) { KovanColor.lineSubtle.frame(height: 1).accessibilityHidden(true) }
    }

    private var statusKey: String {
        switch screen.phase {
        case .waiting: "device.status.waiting"
        case .live: "device.status.live"
        case .ended: "device.status.ended"
        }
    }

    private func keyButton(_ titleKey: String, _ key: DeviceKey) -> some View {
        Button {
            model.devices.screens.send(.key(key), to: screen.id)
        } label: {
            Text(kv: titleKey)
        }
        .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
        .disabled(screen.phase != .live)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch screen.phase {
        case .live, .waiting:
            // The surface is in the window before the first picture arrives, so that picture is drawn.
            DeviceHostView(display: model.devices.screens.display(for: screen), onClick: onClick)
                .overlay {
                    if screen.phase == .waiting {
                        message("device.waiting.title", "device.waiting.hint", action: nil)
                            .background(KovanColor.surfaceGround)
                    }
                }
        case .ended:
            message("device.ended.title", "device.ended.hint", action: "device.retry")
        }
    }

    private func message(_ titleKey: String, _ hintKey: String, action: String?) -> some View {
        VStack(spacing: 10) {
            Text(kv: titleKey)
                .font(KovanFont.interface(14, .semibold))
                .foregroundStyle(KovanColor.inkStrong)
            Text(kv: hintKey)
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let action {
                Button {
                    model.devices.screens.retry(screen.id)
                } label: {
                    Text(kv: action)
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Hosts the surface of a device tab. Showing it does not take the keyboard; clicking it does.
private struct DeviceHostView: NSViewRepresentable {
    let display: any DeviceDisplaying
    /// Called when a click lands on the picture (a split's pane gets the focus with it).
    var onClick: (@MainActor () -> Void)?

    func makeNSView(context: Context) -> EditorContainerView {
        EditorContainerView()
    }

    func updateNSView(_ container: EditorContainerView, context: Context) {
        container.onClick = onClick
        container.show(display.view)
    }
}
