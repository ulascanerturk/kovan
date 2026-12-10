import SwiftUI

extension Text {
    /// A text from this package's String Catalog.
    init(kv key: String) {
        self.init(LocalizedStringKey(key), bundle: Strings.bundle)
    }
}

/// Strings from this package's String Catalog, for places that need a `String`.
enum Strings {
    /// The localization of this package that best matches the user's preferred languages.
    ///
    /// Resolved here instead of left to the main bundle: an executable built by SwiftPM has no
    /// Info.plist that lists localizations, and would otherwise always show the development language.
    static let bundle: Bundle = {
        guard let preferred = language, let path = Bundle.module.path(forResource: preferred, ofType: "lproj"),
            let localized = Bundle(path: path)
        else { return .module }
        return localized
    }()

    /// The language code of ``bundle`` (`"tr"`, `"en"`); dates and numbers follow it, not the system region.
    static let language: String? = Bundle.preferredLocalizations(
        from: Bundle.module.localizations,
        forPreferences: Locale.preferredLanguages
    ).first

    static func text(_ key: String) -> String {
        NSLocalizedString(key, bundle: bundle, comment: "")
    }

    /// The text of `key` in a specific language (`"tr"`, `"en"`); the user's language when nil or unknown.
    static func text(_ key: String, language: String?) -> String {
        guard let language, let path = Bundle.module.path(forResource: language, ofType: "lproj"),
            let localized = Bundle(path: path)
        else { return text(key) }
        return NSLocalizedString(key, bundle: localized, comment: "")
    }

    static func format(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: text(key), locale: .current, arguments: arguments)
    }
}
