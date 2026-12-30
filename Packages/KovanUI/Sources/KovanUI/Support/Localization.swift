import Foundation
import Observation
import SwiftUI
import os

extension Text {
    /// A text from this package's String Catalog.
    init(kv key: String) {
        self.init(LocalizedStringKey(key), bundle: Strings.bundle)
    }
}

/// Holds the language the texts are read in and tells the views when it changes.
///
/// Whoever reads ``bundle`` or ``code`` while SwiftUI evaluates a view depends on the language like on any
/// other observed value, so a new choice redraws every text without a restart (design §15.19). Texts are
/// also read off the main actor, hence the lock instead of an actor.
final class Localizer: Observable, Sendable {
    /// The language of the app.
    static let shared = Localizer()

    private struct Localization: Sendable {
        var bundle: Bundle
        var code: String?
    }

    private let registrar = ObservationRegistrar()
    private let current: OSAllocatedUnfairLock<Localization>

    /// Starts in the language macOS gives the app.
    init() {
        current = OSAllocatedUnfairLock(initialState: Self.localization(of: .system))
    }

    /// The localized resources of the language.
    var bundle: Bundle {
        registrar.access(self, keyPath: \.bundle)
        return current.withLock { $0.bundle }
    }

    /// The language code of ``bundle`` (`"tr"`, `"en"`).
    var code: String? {
        registrar.access(self, keyPath: \.code)
        return current.withLock { $0.code }
    }

    /// Changes the language.
    func use(_ language: AppLanguage) {
        let next = Self.localization(of: language)
        guard next.code != current.withLock({ $0.code }) else { return }
        registrar.withMutation(of: self, keyPath: \.bundle) {
            registrar.withMutation(of: self, keyPath: \.code) {
                current.withLock { $0 = next }
            }
        }
    }

    /// Resolved here instead of left to the main bundle: an executable built by SwiftPM has no
    /// Info.plist that lists localizations, and would otherwise always show the development language.
    private static func localization(of language: AppLanguage) -> Localization {
        let code =
            language.code
            ?? Bundle.preferredLocalizations(
                from: Bundle.module.localizations, forPreferences: Locale.preferredLanguages
            ).first
        guard let code, let path = Bundle.module.path(forResource: code, ofType: "lproj"),
            let localized = Bundle(path: path)
        else { return Localization(bundle: .module, code: code) }
        return Localization(bundle: localized, code: code)
    }
}

/// Strings from this package's String Catalog, for places that need a `String`.
enum Strings {
    /// The localized resources of the app's language.
    static var bundle: Bundle { Localizer.shared.bundle }

    /// The language code of ``bundle`` (`"tr"`, `"en"`); dates and numbers follow it, not the system region.
    static var language: String? { Localizer.shared.code }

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
