import AppKit
import Foundation

#if canImport(Sparkle)
    import Sparkle
#endif

/// Where updates come from, as the bundle's Info.plist states it (`SUFeedURL`, `SUPublicEDKey`, written
/// by `scripts/make-app.sh` from `scripts/update-feed.json`; ADR-0020).
struct UpdateConfiguration: Equatable {
    /// The appcast's address.
    var feedURL: URL?
    /// The EdDSA public key that update archives must be signed with.
    var publicKey: String?

    /// Reads the keys of an Info.plist dictionary.
    init(infoDictionary: [String: Any]?) {
        let feed = (infoDictionary?["SUFeedURL"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let key = (infoDictionary?["SUPublicEDKey"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        feedURL = URL(string: feed).flatMap { $0.scheme == "https" ? $0 : nil }
        publicKey = key.isEmpty ? nil : key
    }

    /// Whether an updater may run: an https feed and a signing key.
    var isComplete: Bool { feedURL != nil && publicKey != nil }
}

/// Where ``UpdatePreferences`` keeps its values: `UserDefaults` in the app, memory in tests (a
/// `UserDefaults` suite would leave a file in the real `~/Library/Preferences`).
protocol UpdatePreferenceStore {
    func bool(forKey key: String) -> Bool
    func set(_ value: Bool, forKey key: String)
}

extension UserDefaults: UpdatePreferenceStore {}

/// The user's update choices that Sparkle does not keep itself.
struct UpdatePreferences {
    /// `UserDefaults` key of the beta channel choice.
    static let betaKey = "updates.betaChannel"
    /// The appcast channel of pre-releases.
    static let betaChannel = "beta"

    let defaults: any UpdatePreferenceStore

    /// Whether pre-releases are offered; off by default.
    var receivesBeta: Bool {
        get { defaults.bool(forKey: Self.betaKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.betaKey) }
    }

    /// The appcast channels besides the default (stable) one that updates may come from.
    var allowedChannels: Set<String> { receivesBeta ? [Self.betaChannel] : [] }
}

/// Software updates through Sparkle: started only in a bundled, non-demo build whose bundle names a
/// feed and a key, so development builds never reach the network. Automatic checks follow Sparkle's own
/// permission question; the user can check by hand, turn automatic checks off and opt into betas.
@MainActor
final class UpdateController: NSObject {
    /// Why the updater does not run, or nil when it runs.
    enum Unavailability: Equatable {
        case unbundled, demo, notConfigured, noFramework
    }

    let unavailability: Unavailability?
    /// Called when the user changed a choice here, in the Kovan menu.
    var onPreferenceChange: (@MainActor () -> Void)?
    private let preferences: UpdatePreferences
    #if canImport(Sparkle)
        private var controller: SPUStandardUpdaterController?
    #endif

    /// Decides, without side effects, whether an updater may start.
    static func unavailability(
        isBundled: Bool, isDemo: Bool, configuration: UpdateConfiguration, hasFramework: Bool
    ) -> Unavailability? {
        if !isBundled { return .unbundled }
        if isDemo { return .demo }
        if !configuration.isComplete { return .notConfigured }
        if !hasFramework { return .noFramework }
        return nil
    }

    init(
        isBundled: Bool, isDemo: Bool, bundle: Bundle = .main,
        defaults: any UpdatePreferenceStore = UserDefaults.standard
    ) {
        preferences = UpdatePreferences(defaults: defaults)
        #if canImport(Sparkle)
            let hasFramework = true
        #else
            let hasFramework = false
        #endif
        unavailability = Self.unavailability(
            isBundled: isBundled, isDemo: isDemo,
            configuration: UpdateConfiguration(infoDictionary: bundle.infoDictionary), hasFramework: hasFramework)
        super.init()
        #if canImport(Sparkle)
            if unavailability == nil {
                controller = SPUStandardUpdaterController(
                    startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
            }
        #endif
    }

    /// Whether the updater runs.
    var isAvailable: Bool { unavailability == nil }

    /// Whether Kovan looks for updates by itself. Sparkle keeps this choice itself.
    var checksAutomatically: Bool {
        get {
            #if canImport(Sparkle)
                return controller?.updater.automaticallyChecksForUpdates ?? false
            #else
                return false
            #endif
        }
        set {
            #if canImport(Sparkle)
                controller?.updater.automaticallyChecksForUpdates = newValue
            #endif
        }
    }

    /// Whether pre-releases are offered.
    var receivesBeta: Bool {
        get { preferences.receivesBeta }
        set { preferences.receivesBeta = newValue }
    }

    // MARK: Menu actions

    /// "Güncellemeleri Denetle…"
    @objc func checkForUpdates(_ sender: Any?) {
        #if canImport(Sparkle)
            controller?.checkForUpdates(sender)
        #endif
    }

    /// "Güncellemeleri Otomatik Denetle"
    @objc func toggleAutomaticChecks(_ sender: Any?) {
        checksAutomatically.toggle()
        onPreferenceChange?()
    }

    /// "Beta Sürümlerini Al"
    @objc func toggleBetaChannel(_ sender: Any?) {
        receivesBeta.toggle()
        onPreferenceChange?()
    }
}

extension UpdateController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(checkForUpdates(_:)):
            #if canImport(Sparkle)
                return controller?.updater.canCheckForUpdates ?? false
            #else
                return false
            #endif
        case #selector(toggleAutomaticChecks(_:)):
            menuItem.state = checksAutomatically ? .on : .off
            return isAvailable
        case #selector(toggleBetaChannel(_:)):
            menuItem.state = receivesBeta ? .on : .off
            return isAvailable
        default:
            return true
        }
    }
}

#if canImport(Sparkle)
    extension UpdateController: SPUUpdaterDelegate {
        nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
            UpdatePreferences(defaults: UserDefaults.standard).allowedChannels
        }
    }
#endif
