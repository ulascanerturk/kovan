import AppKit
import KovanCore
import KovanTerminal
import Testing

@testable import Kovan
@testable import KovanUI

/// The theme reaches the whole app and the terminals (sdd 15.7).
@Suite("Theme controller", .serialized)
@MainActor
struct ThemeControllerTests {
    /// Preferences that hold a theme and count the writes.
    private final class StoredPreferences: WindowPreferencesStoring {
        var preferences: WindowPreferences?

        init(theme: AppTheme?) {
            preferences = theme.map { WindowPreferences(inspectorWidth: 300, theme: $0) }
        }

        func load() -> WindowPreferences? { preferences }
        func save(_ preferences: WindowPreferences) { self.preferences = preferences }
    }

    private func model(stored theme: AppTheme?) -> AppModel {
        let sessions = SessionStore(
            dependencies: SessionDependencies(
                host: PTYHost(), makeEngine: { TerminalEngines.makeDefault(forCapture: true) },
                shellSpec: { _, directory in
                    SpawnSpec(executable: "/bin/sh", arguments: [], workingDirectory: directory, environment: [:])
                },
                appearance: TerminalTheme.dark))
        let model = AppModel(workspace: WorkspaceStore(), sessions: sessions, accounts: AccountStore())
        model.layout.preferences = StoredPreferences(theme: theme)
        return model
    }

    /// Runs `body` and gives the test process its appearance back.
    private func keepingAppearance(_ body: (NSApplication) throws -> Void) rethrows {
        let app = NSApplication.shared
        let before = app.appearance
        defer { app.appearance = before }
        try body(app)
    }

    @Test("without a stored theme the app is dark; a stored one applies before any window is made")
    func launch() {
        keepingAppearance { app in
            let first = model(stored: nil)
            let dark = ThemeController(model: first)
            #expect(app.appearance?.isDark == true)
            #expect(first.sessions.dependencies.appearance == TerminalTheme.dark)

            let second = model(stored: .light)
            let light = ThemeController(model: second)
            #expect(app.appearance?.isDark == false)
            #expect(second.sessions.dependencies.appearance == TerminalTheme.light)
            withExtendedLifetime((dark, light)) {}
        }
    }

    @Test("picking a theme changes the app, its windows and alerts, and the terminals at once")
    func change() {
        keepingAppearance { app in
            let model = model(stored: nil)
            let controller = ThemeController(model: model)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false

            model.setTheme(.light)
            #expect(!window.effectiveAppearance.isDark)
            // Kovan makes an alert when it shows it.
            #expect(!NSAlert().window.effectiveAppearance.isDark)
            #expect(model.sessions.dependencies.appearance == TerminalTheme.light)

            model.setTheme(.dark)
            #expect(window.effectiveAppearance.isDark)
            #expect(NSAlert().window.effectiveAppearance.isDark)
            #expect(model.sessions.dependencies.appearance == TerminalTheme.dark)

            // "System" leaves the choice to macOS, whichever appearance it has now.
            model.setTheme(.system)
            #expect(app.appearance == nil)
            let expected = TerminalTheme.of(isDark: app.effectiveAppearance.isDark)
            #expect(model.sessions.dependencies.appearance == expected)
            window.close()
            withExtendedLifetime(controller) {}
        }
    }

    @Test("the theme of a capture is not taken from the store and stays for the launch")
    func forced() {
        keepingAppearance { app in
            let model = model(stored: .dark)
            let controller = ThemeController(model: model, forced: .light)
            #expect(app.appearance?.isDark == false)
            #expect(model.theme == .dark)
            model.setTheme(.system)
            #expect(app.appearance?.isDark == false)
            withExtendedLifetime(controller) {}
        }
    }
}
