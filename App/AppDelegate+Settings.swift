import AppKit
import KovanUI

/// The settings screen and the language of the app (design §15.19).
extension AppDelegate {
    /// Kovan → Settings… (⌘,), design §15.19.
    @objc func openSettings(_ sender: Any?) {
        mainWindowController?.openSettings()
    }

    /// The updater and the choices the settings screen keeps outside the window state. A development build
    /// and the demo leave no preferences behind.
    func makeSettings() -> SettingsServices {
        let defaults: any UpdatePreferenceStore =
            locations.isBundled && !launchMode.isDemo ? UserDefaults.standard : TransientPreferences()
        let updates = UpdateController(
            isBundled: locations.isBundled, isDemo: launchMode.isDemo, defaults: defaults)
        self.updates = updates
        return SettingsServices(defaults: defaults, updates: updates)
    }

    /// View → Theme: the tag is the theme's position in `AppTheme.allCases`.
    @objc func selectTheme(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag, AppTheme.allCases.indices.contains(tag) else { return }
        model?.setTheme(AppTheme.allCases[tag])
    }

    /// Rebuilds what AppKit holds in the old language: the menu bar and the diagnostic bundle's window.
    func languageChanged() {
        if let updates { NSApp.mainMenu = MainMenu.make(updates: updates) }
        diagnostics?.languageChanged()
        mainWindowController?.languageChanged()
    }

    /// `KOVAN_OPEN_SETTINGS` and `KOVAN_LANGUAGE`.
    func showSettingsForCapture(of model: AppModel, in controller: MainWindowController) {
        if launchMode.opensSettings { controller.openSettings() }
        guard let language = launchMode.language else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            model.setLanguage(language)
        }
    }
}
