import Foundation

/// The language of Kovan's own texts (design §15.19). It does not reach the sessions: their `LANG` and
/// the language of an agent CLI stay as they are.
public enum AppLanguage: String, CaseIterable, Sendable {
    /// The first language of the user's list in macOS that Kovan has.
    case system
    case turkish = "tr"
    case english = "en"

    /// The code of a fixed language; nil follows macOS.
    var code: String? { self == .system ? nil : rawValue }

    /// The name on the settings screen. A language is written in itself, so that it can be found by
    /// someone who does not read the current one.
    var title: String {
        switch self {
        case .system: Strings.text("settings.language.system")
        case .turkish: "Türkçe"
        case .english: "English"
        }
    }
}

extension AppModel {
    /// Changes the language of the app; the choice is kept in `window.json`.
    public func setLanguage(_ language: AppLanguage) {
        guard language != self.language else { return }
        self.language = language
        onLanguageChange?(language)
    }

    /// Takes the stored language. The app calls this before its menu and window are made.
    public func restoreLanguage() {
        layout.isRestoring = true
        defer { layout.isRestoring = false }
        language = layout.preferences?.load()?.language ?? .system
    }
}
