import Foundation

/// The theme of the app (design §15.7).
extension AppModel {
    /// Changes the theme; the choice is kept in `window.json`.
    public func setTheme(_ theme: AppTheme) {
        guard theme != self.theme else { return }
        self.theme = theme
        onThemeChange?(theme)
    }

    /// Takes the stored theme. The app calls this before its window is shown, ahead of the rest of the
    /// window state, so that a light window does not open dark.
    public func restoreTheme() {
        layout.isRestoring = true
        defer { layout.isRestoring = false }
        theme = layout.preferences?.load()?.theme ?? .dark
    }
}
