import Foundation
import KovanCore
import Observation
import Testing

@testable import KovanUI

/// The choices kept outside the window state, in memory.
@MainActor
private final class FakeSettings: SettingsServicing {
    var playsApprovalSound = false
    var canUpdate = true
    var checksForUpdates = false
    var receivesBeta = false
    var onChange: (@MainActor () -> Void)?
}

/// A flag an observation callback may set from any thread.
private final class Flag: @unchecked Sendable {  // guarded by the lock
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// The settings screen and the language (sdd 15.19). No test changes the language of the process: the other
/// suites read their texts from it at the same time.
@Suite("Settings")
@MainActor
struct SettingsTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-settings-\(UUID().uuidString)").appendingPathComponent("window.json")
    }

    // MARK: Language

    @Test("the language follows macOS by default, survives a launch and falls back when it is unknown")
    func storage() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = FileWindowPreferences(fileURL: file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A file of a version before the settings screen.
        try Data(#"{"inspectorWidth": 320, "theme": "light"}"#.utf8).write(to: file)
        #expect(store.load()?.language == .system)
        for language in AppLanguage.allCases {
            store.save(WindowPreferences(inspectorWidth: 320, theme: .light, language: language))
            #expect(store.load()?.language == language)
            #expect(store.load()?.theme == .light)
        }
        try Data(#"{"inspectorWidth": 320, "language": "de"}"#.utf8).write(to: file)
        #expect(store.load()?.language == .system)
        #expect(store.load()?.inspectorWidth == 320)
    }

    @Test("restoring the language writes nothing; picking one tells the app and is written")
    func modelLanguage() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = FileWindowPreferences(fileURL: file)
        store.save(WindowPreferences(inspectorWidth: 320, language: .english))
        let written = try Data(contentsOf: file)

        let model = StoreFixture().model
        model.layout.preferences = store
        model.restoreLanguage()
        #expect(model.language == .english)
        model.layout.flush()
        #expect(try Data(contentsOf: file) == written)

        var applied: [AppLanguage] = []
        model.onLanguageChange = { applied.append($0) }
        model.setLanguage(.english)
        #expect(applied.isEmpty)
        model.setLanguage(.turkish)
        #expect(applied == [.turkish])
        model.layout.flush()
        #expect(store.load()?.language == .turkish)
    }

    @Test("a localizer reads the texts of its language and tells who read them when it changes")
    func localizer() {
        let localizer = Localizer()
        func title() -> String { NSLocalizedString("settings.title", bundle: localizer.bundle, comment: "") }
        localizer.use(.turkish)
        #expect(title() == "Ayarlar")
        #expect(localizer.code == "tr")

        let changed = Flag()
        withObservationTracking {
            _ = title()
        } onChange: {
            changed.set()
        }
        // The same language again redraws nothing.
        localizer.use(.turkish)
        #expect(!changed.isSet)
        localizer.use(.english)
        #expect(changed.isSet)
        #expect(title() == "Settings")
        #expect(localizer.code == "en")

        localizer.use(.system)
        #expect(localizer.code == Localizer().code)
    }

    @Test("a language is named in itself")
    func languageNames() {
        #expect(AppLanguage.turkish.title == "Türkçe")
        #expect(AppLanguage.english.title == "English")
        #expect(AppLanguage.system.title == Strings.text("settings.language.system"))
    }

    // MARK: Screen

    @Test("every choice applies at once to where it is kept")
    func choices() {
        let app = StoreFixture().model
        let services = FakeSettings()
        let screen = SettingsScreenModel(app: app, services: services)

        screen.language = .turkish
        screen.theme = .light
        screen.keepsAutopilotDecisions = true
        #expect(app.language == .turkish && app.theme == .light && app.keepsAutopilotDecisions)

        // The app only knows toggles here: setting the value it has must not flip it.
        screen.showsPullRequests = false
        screen.showsSimulatorPane = false
        #expect(!app.showsPullRequests && !app.showsSimulatorPane)
        screen.showsPullRequests = true
        screen.showsSimulatorPane = true
        screen.showsPullRequests = true
        #expect(app.showsPullRequests && app.showsSimulatorPane)

        screen.playsApprovalSound = true
        screen.checksForUpdates = true
        screen.receivesBeta = true
        #expect(services.playsApprovalSound && services.checksForUpdates && services.receivesBeta)
    }

    @Test("a choice made in the menu while the screen is open redraws it")
    func changedElsewhere() {
        let services = FakeSettings()
        let screen = SettingsScreenModel(app: StoreFixture().model, services: services)
        let changed = Flag()
        withObservationTracking {
            _ = screen.receivesBeta
        } onChange: {
            changed.set()
        }
        services.receivesBeta = true
        services.onChange?()
        #expect(changed.isSet)
        #expect(screen.receivesBeta)
    }

    @Test("esc closes the screen, other keys go to its controls, and the accounts are one step away")
    func keysAndAccounts() {
        let app = StoreFixture().model
        let screen = SettingsScreenModel(app: app, services: FakeSettings())
        var events: [String] = []
        screen.onDismiss = { events.append("dismiss") }
        app.onOpenAccounts = { events.append("accounts") }
        for key in [OverlayKey.return, .space, .tab, .up] { #expect(!screen.handleKey(key)) }
        #expect(events.isEmpty)
        screen.openAccounts()
        #expect(screen.handleKey(.escape))
        #expect(events == ["accounts", "dismiss"])
    }

    @Test("the palette opens the settings, found by what they hold")
    func palette() throws {
        let app = StoreFixture().model
        var opened = 0
        app.onOpenSettings = { opened += 1 }
        let items = CommandItemSource(app: app).items()
        let item = try #require(items.first { $0.action == .command(.openSettings) })
        #expect(item.shortcut == "⌘,")
        #expect(items.first { $0.action == .command(.openAccounts) }?.shortcut == "⌥⌘,")
        for query in ["dil", "language", "tercih"] {
            let palette = PaletteModel(app: app)
            palette.present(scope: .commands, query: query)
            #expect(palette.sections.flatMap(\.rows).contains { $0.id == item.id }, Comment(rawValue: query))
        }
        let palette = PaletteModel(app: app)
        palette.present()
        palette.run(item.id)
        #expect(opened == 1)
    }

    @Test("every text of the screen is there in both languages")
    func texts() {
        let keys =
            ["title", "language", "language.hint", "language.system", "theme", "theme.hint"]
            + ["general", "notifications", "sidebar", "assistant", "updates", "experimental"].map { "section.\($0)" }
            + ["approvalSound", "pullRequests", "automaticUpdates", "betaUpdates", "simulatorPane"]
            .flatMap { [$0, "\($0).hint"] } + ["autopilotDecisions.hint"]
        for key in keys.map({ "settings.\($0)" }) + ["menu.app.settings", "palette.command.settings"] {
            for language in ["tr", "en"] {
                #expect(Strings.text(key, language: language) != key, "\(key) in \(language)")
            }
            #expect(Strings.text(key, language: "tr") != Strings.text(key, language: "en"), Comment(rawValue: key))
        }
    }
}
