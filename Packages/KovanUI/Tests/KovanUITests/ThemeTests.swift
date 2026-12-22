import AppKit
import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Theme")
@MainActor
struct ThemeTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests")

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-theme-\(UUID().uuidString)").appendingPathComponent("window.json")
    }

    @Test("the theme is dark by default, survives a launch and falls back to dark when it is unknown")
    func storage() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = FileWindowPreferences(fileURL: file)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A file of a version before the light theme.
        try Data(#"{"inspectorWidth": 320}"#.utf8).write(to: file)
        #expect(store.load()?.theme == .dark)
        for theme in AppTheme.allCases {
            store.save(WindowPreferences(inspectorWidth: 320, theme: theme))
            #expect(store.load()?.theme == theme)
        }
        try Data(#"{"inspectorWidth": 320, "theme": "sepia"}"#.utf8).write(to: file)
        #expect(store.load()?.theme == .dark)
        #expect(store.load()?.inspectorWidth == 320)
    }

    @Test("restoring the theme writes nothing; picking one tells the app and is written")
    func modelTheme() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = FileWindowPreferences(fileURL: file)
        store.save(WindowPreferences(inspectorWidth: 320, theme: .light))
        let written = try Data(contentsOf: file)

        let model = StoreFixture().model
        model.layout.preferences = store
        #expect(model.theme == .dark)
        model.restoreTheme()
        #expect(model.theme == .light)
        model.layout.flush()
        #expect(try Data(contentsOf: file) == written)

        var applied: [AppTheme] = []
        model.onThemeChange = { applied.append($0) }
        model.setTheme(.light)
        #expect(applied.isEmpty)
        model.setTheme(.system)
        #expect(applied == [.system])
        model.layout.flush()
        #expect(store.load()?.theme == .system)
    }

    @Test("dark and light name an appearance, system leaves it to macOS")
    func appearances() {
        #expect(AppTheme.dark.appearance?.isDark == true)
        #expect(AppTheme.light.appearance?.isDark == false)
        #expect(AppTheme.system.appearance == nil)
    }

    @Test("a theme change reaches open terminals and those opened later")
    func terminals() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let open = try await sessions.openShell(in: group, cwd: home)
        sessions.setTerminalAppearance(TerminalTheme.light)
        #expect((sessions.sessions[open]?.surface as? FakeSurface)?.appearance == TerminalTheme.light)
        let later = try await sessions.openShell(in: group, cwd: home)
        #expect((sessions.sessions[later]?.surface as? FakeSurface)?.appearance == TerminalTheme.light)
    }

    @Test("the palette offers the two themes that are not in use and switches to them")
    func palette() {
        let model = StoreFixture().model
        func offered() -> [AppTheme] {
            CommandItemSource(app: model).items().compactMap {
                if case .command(.setTheme(let theme)) = $0.action { theme } else { nil }
            }
        }
        #expect(offered() == [.light, .system])
        model.setTheme(.light)
        #expect(offered() == [.dark, .system])
        for theme in AppTheme.allCases {
            for key in ["palette.command.theme.\(theme.rawValue)", "menu.view.theme.\(theme.rawValue)"] {
                #expect(Strings.text(key) != key)
            }
        }
    }
}
