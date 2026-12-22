import AppKit

/// The theme the user picked (design §15.7). It applies to the whole app: every window and alert, the
/// terminals, the editor, and the appearance a page in the browser pane sees.
public enum AppTheme: String, CaseIterable, Sendable {
    /// The design system's primary theme, and the default.
    case dark
    case light
    /// Follows the appearance of macOS.
    case system

    /// The appearance the app is given; nil follows macOS.
    public var appearance: NSAppearance? {
        switch self {
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        case .system: nil
        }
    }
}
