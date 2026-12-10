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

    @Test("a first launch keeps the design defaults")
    func defaults() async {
        let (model, _) = makeModel(MemoryStorage())
        model.layout.preferences = MemoryWindowPreferences()
        await model.restore()

        #expect(model.isInspectorVisible)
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
