import AppKit
import KovanUI

/// Gives the app the theme the user picked (design §15.7) and passes the resulting appearance on to the
/// terminals, which do not follow it by themselves.
@MainActor
final class ThemeController {
    private var observation: NSKeyValueObservation?

    /// Applies the stored theme; call it before the first window is made.
    /// - Parameter forced: the theme of a capture (`KOVAN_THEME`); it is not stored and stays for the launch.
    init(model: AppModel, forced: AppTheme? = nil) {
        model.restoreTheme()
        NSApp.appearance = (forced ?? model.theme).appearance
        if forced == nil {
            model.onThemeChange = { NSApp.appearance = $0.appearance }
        }
        // Also fires when macOS changes its appearance while the theme is "system".
        observation = NSApp.observe(\.effectiveAppearance, options: [.initial]) { [weak model] _, _ in
            MainActor.assumeIsolated {
                let isDark = NSApp.effectiveAppearance.isDark
                model?.sessions.setTerminalAppearance(TerminalTheme.of(isDark: isDark))
            }
        }
    }
}
