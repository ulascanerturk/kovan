import AppKit
import SwiftUI

/// What a double click on the title bar does — the user's choice in System Settings ▸ Desktop & Dock
/// ("Double-click a window's title bar to"), stored in the global key `AppleActionOnDoubleClick`.
enum TitlebarDoubleClickAction: Equatable {
    /// Zoom: fill the screen, and back to the previous frame on the next double click.
    case zoom
    /// Minimise into the Dock.
    case minimize
    /// Do nothing.
    case none

    /// The defaults key the system writes the choice to.
    static let defaultsKey = "AppleActionOnDoubleClick"

    /// Maps the stored value; an unset or unknown value is the system default, zoom ("Maximize", and
    /// "Fill" of newer systems, both grow the window to the screen).
    init(preference: String?) {
        switch preference {
        case "Minimize": self = .minimize
        case "None": self = .none
        default: self = .zoom
        }
    }

    /// The user's current choice.
    static func current(_ defaults: UserDefaults = .standard) -> TitlebarDoubleClickAction {
        TitlebarDoubleClickAction(preference: defaults.string(forKey: defaultsKey))
    }

    /// Applies the action to `window`.
    @MainActor
    func perform(on window: NSWindow) {
        switch self {
        case .zoom: window.performZoom(nil)
        case .minimize: window.performMiniaturize(nil)
        case .none: break
        }
    }
}

/// The empty area of the custom title bar, placed behind its controls: a drag moves the window and a
/// double click zooms it (or what the user chose), as the system title bar does. The SwiftUI bar would
/// otherwise take these clicks and the window would neither move nor zoom from it.
struct TitlebarDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        TitlebarDragView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// The AppKit view behind ``TitlebarDragArea``.
private final class TitlebarDragView: NSView {
    // The window is moved here, explicitly; AppKit must not start a move of its own as well.
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            // Full screen has no zoom or minimise from the title bar.
            guard !window.styleMask.contains(.fullScreen) else { return }
            TitlebarDoubleClickAction.current().perform(on: window)
        } else {
            window.performDrag(with: event)
        }
    }
}
