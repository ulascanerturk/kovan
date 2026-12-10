import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// Window preferences kept in memory, standing in for `UserDefaults`.
@MainActor
final class MemoryWindowPreferences: WindowPreferencesStoring {
    var stored: WindowPreferences?
    var saveCount = 0

    func load() -> WindowPreferences? { stored }

    func save(_ preferences: WindowPreferences) {
        stored = preferences
        saveCount += 1
    }
}

@Suite("Window state")
@MainActor
struct WindowLayoutTests {
    @Test("the inspector and both widths survive a relaunch")
    func roundTrip() async {
        let storage = MemoryStorage()
        let preferences = MemoryWindowPreferences()
        let (first, _) = makeModel(storage)
        first.layout.preferences = preferences
        first.layout.saveDelay = .milliseconds(1)
        await first.restore()

        first.isInspectorVisible = false
        first.layout.setWidths(sidebar: 340, inspector: 380)
        await first.shutdown()

        let (second, _) = makeModel(storage)
        second.layout.preferences = preferences
        var restoredCalls = 0
        second.layout.onRestored = { restoredCalls += 1 }
        await second.restore()

        #expect(!second.isInspectorVisible)
        #expect(second.layout.sidebarWidth == 340)
        #expect(second.layout.inspectorWidth == 380)
        #expect(restoredCalls == 1)
        #expect(await storage.record.sidebarWidth == 340)
        #expect(await storage.record.inspectorOpen == false)
    }

    @Test("a hidden sidebar stays hidden after a relaunch; the inspector's state is the record's")
    func sidebarVisibility() async {
        let storage = MemoryStorage()
        let preferences = MemoryWindowPreferences()
        let (first, _) = makeModel(storage)
        first.layout.preferences = preferences
        first.layout.saveDelay = .milliseconds(1)
        await first.restore()

        first.isSidebarVisible = false
        await first.shutdown()
        #expect(preferences.stored?.sidebarVisible == false)
        #expect(await storage.record.inspectorOpen == true)

        let (second, _) = makeModel(storage)
        second.layout.preferences = preferences
        await second.restore()
        #expect(!second.isSidebarVisible)
        #expect(second.isInspectorVisible)
    }

    @Test("the title bar buttons and the palette reach the window controller's toggles")
    func toggles() async {
        let (model, _) = makeModel(MemoryStorage())
        var sidebar = 0
        var inspector = 0
        model.onToggleSidebar = { sidebar += 1 }
        model.onToggleInspector = { inspector += 1 }

        model.toggleSidebar()
        model.toggleInspector()
        model.toggleInspector()

        #expect(sidebar == 1)
        #expect(inspector == 2)
    }

    @Test("a first launch keeps the design defaults")
    func defaults() async {
        let (model, _) = makeModel(MemoryStorage())
        model.layout.preferences = MemoryWindowPreferences()
        await model.restore()

        #expect(model.isInspectorVisible)
        #expect(model.isSidebarVisible)
        #expect(model.layout.sidebarWidth == 288)
        #expect(model.layout.inspectorWidth == 300)
    }

    @Test("a divider drag writes once, after the widths stop changing")
    func debounce() async throws {
        let preferences = MemoryWindowPreferences()
        let (model, _) = makeModel(MemoryStorage())
        model.layout.preferences = preferences
        model.layout.saveDelay = .milliseconds(80)
        await model.restore()

        for width in stride(from: 300.0, through: 340, by: 4) {
            model.layout.setWidths(sidebar: width)
        }
        model.layout.setWidths(inspector: 350)
        #expect(preferences.saveCount == 0)

        #expect(await eventually { preferences.saveCount >= 1 })
        #expect(preferences.saveCount == 1)
        #expect(preferences.stored?.inspectorWidth == 350)
    }

    @Test("restoring does not write, and widths outside the pane limits are ignored or clamped")
    func limits() async {
        let storage = MemoryStorage()
        await storage.set(WorkspaceRecord(sidebarWidth: 900, inspectorOpen: true))
        let preferences = MemoryWindowPreferences()
        preferences.stored = WindowPreferences(inspectorWidth: 20)
        let (model, _) = makeModel(storage)
        model.layout.preferences = preferences
        model.layout.saveDelay = .milliseconds(1)
        await model.restore()
        model.layout.flush()

        #expect(model.layout.sidebarWidth == 420)
        #expect(model.layout.inspectorWidth == 260)
        #expect(preferences.saveCount == 0)

        model.layout.setWidths(sidebar: 10, inspector: 5000)
        #expect(model.layout.sidebarWidth == 420)
        #expect(model.layout.inspectorWidth == 260)
    }

    @Test("a file store keeps its values in the file it was given and starts empty")
    func fileStore() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-window-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("state/window.json")
        let store = FileWindowPreferences(fileURL: file)

        #expect(store.load() == nil)
        store.save(WindowPreferences(inspectorWidth: 333))
        #expect(
            FileWindowPreferences(fileURL: file).load()
                == WindowPreferences(inspectorWidth: 333))
    }

    @Test("a file written by a version that still had the composer is read: the old key is ignored")
    func olderFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-window-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("window.json")
        try Data(#"{"composerVisible":false,"inspectorWidth":350}"#.utf8).write(to: file)

        #expect(FileWindowPreferences(fileURL: file).load() == WindowPreferences(inspectorWidth: 350))
    }

    @Test("the sidebar's visibility is kept in the file; a file without it shows the sidebar")
    func sidebarInFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-window-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("window.json")
        let store = FileWindowPreferences(fileURL: file)

        store.save(WindowPreferences(inspectorWidth: 320, inspectorTab: .explorer, sidebarVisible: false))
        #expect(
            FileWindowPreferences(fileURL: file).load()
                == WindowPreferences(inspectorWidth: 320, inspectorTab: .explorer, sidebarVisible: false))

        try Data(#"{"inspectorWidth":350,"inspectorTab":"session"}"#.utf8).write(to: file)
        #expect(FileWindowPreferences(fileURL: file).load()?.sidebarVisible == true)
    }

    @Test("an unreadable file counts as nothing stored")
    func brokenFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-window-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("window.json")
        try Data("not json".utf8).write(to: file)

        #expect(FileWindowPreferences(fileURL: file).load() == nil)
    }
}

extension MemoryStorage {
    fileprivate func set(_ record: WorkspaceRecord) { self.record = record }
}
