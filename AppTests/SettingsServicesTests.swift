import AppKit
import KovanCore
import KovanTerminal
import KovanUI
import Testing

@testable import Kovan

/// The settings screen's choices outside the window state, and the language at launch (sdd 15.19).
@Suite("Settings services")
@MainActor
struct SettingsServicesTests {
    private func updater(_ defaults: any UpdatePreferenceStore) -> UpdateController {
        UpdateController(isBundled: false, isDemo: false, defaults: defaults)
    }

    @Test("the approval sound and the beta channel are kept under the keys earlier versions used")
    func keys() {
        let defaults = TransientPreferences()
        let services = SettingsServices(defaults: defaults, updates: updater(defaults))
        #expect(!services.playsApprovalSound && !services.receivesBeta)
        services.playsApprovalSound = true
        services.receivesBeta = true
        #expect(defaults.bool(forKey: "notifications.approvalSound"))
        #expect(defaults.bool(forKey: "updates.betaChannel"))
        // A build without an updater offers no update choices.
        #expect(!services.canUpdate && !services.checksForUpdates)
    }

    @Test("a choice in the Kovan menu reaches an open settings screen")
    func menu() {
        let defaults = TransientPreferences()
        let updates = updater(defaults)
        let services = SettingsServices(defaults: defaults, updates: updates)
        var changes = 0
        services.onChange = { changes += 1 }
        updates.toggleBetaChannel(nil)
        #expect(changes == 1)
        #expect(services.receivesBeta)
    }

    @Test("⌘, opens the settings and ⌥⌘, the accounts")
    func shortcuts() throws {
        let menu = MainMenu.make(updates: updater(TransientPreferences()))
        let items = try #require(menu.items.first?.submenu?.items)
        let settings = try #require(items.first { $0.action == #selector(AppCommands.openSettings(_:)) })
        #expect(settings.keyEquivalent == "," && settings.keyEquivalentModifierMask == .command)
        let accounts = try #require(items.first { $0.action == #selector(AppCommands.openAccounts(_:)) })
        #expect(accounts.keyEquivalent == "," && accounts.keyEquivalentModifierMask == [.command, .option])
    }

    @Test("the stored language applies at launch, a newly picked one at once and before the menu is rebuilt")
    func language() {
        final class Stored: WindowPreferencesStoring {
            var preferences: WindowPreferences? = WindowPreferences(inspectorWidth: 300, language: .english)
            func load() -> WindowPreferences? { preferences }
            func save(_ preferences: WindowPreferences) { self.preferences = preferences }
        }
        let sessions = SessionStore(
            dependencies: SessionDependencies(
                host: PTYHost(), makeEngine: { TerminalEngines.makeDefault(forCapture: true) },
                shellSpec: { _, directory in
                    SpawnSpec(executable: "/bin/sh", arguments: [], workingDirectory: directory, environment: [:])
                },
                appearance: TerminalTheme.dark))
        let model = AppModel(workspace: WorkspaceStore(), sessions: sessions, accounts: AccountStore())
        model.layout.preferences = Stored()

        var steps: [String] = []
        let controller = LanguageController(model: model, use: { steps.append($0.rawValue) })
        controller.onChange = { steps.append("rebuilt") }
        #expect(model.language == .english)
        #expect(steps == ["en"])
        model.setLanguage(.turkish)
        #expect(steps == ["en", "tr", "rebuilt"])
    }
}
