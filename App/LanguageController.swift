import KovanUI

/// Gives the app's texts the language the user picked (design §15.19). The views follow by themselves; the
/// parts built once in AppKit (the menu bar, a window's title) are rebuilt through `onChange`.
@MainActor
final class LanguageController {
    /// Called after the texts changed their language.
    var onChange: (@MainActor () -> Void)?

    /// Applies the stored language; call it before the menu bar and the first window are made.
    /// - Parameter use: changes the language of the texts; a test passes its own.
    init(model: AppModel, use: @escaping @MainActor (AppLanguage) -> Void = { KovanStrings.use($0) }) {
        model.restoreLanguage()
        use(model.language)
        model.onLanguageChange = { [weak self] language in
            use(language)
            self?.onChange?()
        }
    }
}
