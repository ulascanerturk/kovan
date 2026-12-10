import AppKit
import Foundation
import Testing

@testable import Kovan

@Suite("Software updates")
@MainActor
struct UpdatesTests {
    private let key = "c2FtcGxlLXB1YmxpYy1rZXktb2YtMzItYnl0ZXMtbG9uZw=="

    @Test("a feed and a key make the configuration complete; an empty or missing value does not")
    func configuration() {
        let complete = UpdateConfiguration(
            infoDictionary: ["SUFeedURL": "https://example.github.io/kovan/appcast.xml", "SUPublicEDKey": key])
        #expect(complete.isComplete)
        #expect(complete.feedURL?.host() == "example.github.io")
        #expect(!UpdateConfiguration(infoDictionary: nil).isComplete)
        #expect(!UpdateConfiguration(infoDictionary: ["SUFeedURL": "", "SUPublicEDKey": key]).isComplete)
        #expect(
            !UpdateConfiguration(infoDictionary: ["SUFeedURL": "https://x.test/a.xml", "SUPublicEDKey": " "]).isComplete
        )
    }

    @Test("only an https feed is accepted")
    func httpsOnly() {
        let plain = UpdateConfiguration(infoDictionary: [
            "SUFeedURL": "http://example.com/appcast.xml", "SUPublicEDKey": key,
        ])
        #expect(plain.feedURL == nil)
        #expect(!plain.isComplete)
    }

    @Test("the updater starts only in a bundled, non-demo, configured build")
    func startConditions() {
        let configured = UpdateConfiguration(
            infoDictionary: ["SUFeedURL": "https://example.github.io/kovan/appcast.xml", "SUPublicEDKey": key])
        let empty = UpdateConfiguration(infoDictionary: nil)
        func reason(
            bundled: Bool = true, demo: Bool = false, _ configuration: UpdateConfiguration, framework: Bool = true
        )
            -> UpdateController.Unavailability?
        {
            UpdateController.unavailability(
                isBundled: bundled, isDemo: demo, configuration: configuration, hasFramework: framework)
        }
        #expect(reason(configured) == nil)
        #expect(reason(bundled: false, configured) == .unbundled)
        #expect(reason(demo: true, configured) == .demo)
        #expect(reason(empty) == .notConfigured)
        #expect(reason(configured, framework: false) == .noFramework)
    }

    @Test("betas are offered only after the user opted in")
    func betaChannel() throws {
        let suite = "kovan-updates-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UpdatePreferences(defaults: defaults)
        #expect(!preferences.receivesBeta)
        #expect(preferences.allowedChannels.isEmpty)
        preferences.receivesBeta = true
        #expect(preferences.allowedChannels == ["beta"])
    }

    @Test("a development build has no updater and its menu items are disabled")
    func developmentBuild() throws {
        let suite = "kovan-updates-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = UpdateController(isBundled: false, isDemo: false, defaults: defaults)
        #expect(!controller.isAvailable)
        for action in [
            #selector(UpdateController.checkForUpdates(_:)), #selector(UpdateController.toggleAutomaticChecks(_:)),
            #selector(UpdateController.toggleBetaChannel(_:)),
        ] {
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
            #expect(!controller.validateMenuItem(item))
        }
    }
}
