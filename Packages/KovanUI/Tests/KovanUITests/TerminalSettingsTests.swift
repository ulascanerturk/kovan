import AppKit
import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

@Suite("Terminal settings")
@MainActor
struct TerminalSettingsTests {
    private let home = FileManager.default.temporaryDirectory
    private let fixture = StoreFixture()

    private func open() async throws -> (TerminalSettingsModel, SessionID, GroupID) {
        let group = fixture.model.workspace.createGroup(name: "bir")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let settings = TerminalSettingsModel(app: fixture.model)
        settings.present(id)
        return (settings, id, group)
    }

    @Test("the window opens with the terminal's name, automatic icon and group")
    func present() async throws {
        let (settings, id, group) = try await open()
        #expect(settings.sessionID == id)
        #expect(settings.name == "zsh")
        #expect(settings.purpose == nil)
        #expect(settings.automaticPurpose == .shell)
        #expect(settings.groupID == group)
        #expect(!settings.hasChanges)
    }

    @Test("saving renames the terminal, and the name then sticks")
    func rename() async throws {
        let (settings, id, _) = try await open()
        var dismissed = 0
        settings.onDismiss = { dismissed += 1 }

        settings.name = "  API sunucusu "
        #expect(settings.hasChanges)
        settings.save()

        let meta = try #require(fixture.model.sessions.sessions[id]?.meta)
        #expect(meta.title == "API sunucusu")
        #expect(meta.titleIsUserSet)
        #expect(dismissed == 1)
        #expect(settings.sessionID == nil)
    }

    @Test("an unchanged or empty name leaves the terminal's own title in charge")
    func nameUntouched() async throws {
        let (settings, id, _) = try await open()
        settings.save()
        #expect(fixture.model.sessions.sessions[id]?.meta.titleIsUserSet == false)

        settings.present(id)
        settings.name = "   "
        #expect(!settings.hasChanges)
        settings.save()
        #expect(fixture.model.sessions.sessions[id]?.meta.title == "zsh")
        #expect(fixture.model.sessions.sessions[id]?.meta.titleIsUserSet == false)
    }

    @Test("an icon chosen here is the terminal's purpose until it is set back to automatic")
    func icon() async throws {
        let (settings, id, _) = try await open()
        settings.purpose = .deploy
        #expect(settings.hasChanges)
        settings.save()
        #expect(fixture.model.sessions.sessions[id]?.meta.purpose == .deploy)
        #expect(fixture.model.sessions.sessions[id]?.meta.purposeSource == .manual)

        settings.present(id)
        #expect(settings.purpose == .deploy)
        #expect(settings.automaticPurpose == nil)
        settings.purpose = nil
        settings.save()
        #expect(fixture.model.sessions.sessions[id]?.meta.purposeSource == .automatic)
        #expect(fixture.model.sessions.sessions[id]?.meta.purpose == .shell)
    }

    @Test("choosing another group moves the terminal there")
    func group() async throws {
        let (settings, id, _) = try await open()
        let other = fixture.model.workspace.createGroup(name: "iki")
        #expect(settings.groups.map(\.name) == ["bir", "iki"])

        settings.groupID = other
        settings.save()

        #expect(fixture.model.sessions.sessions[id]?.meta.groupID == other)
        #expect(fixture.model.sessions.sessions(in: other).map(\.id) == [id])
    }

    @Test("cancelling applies nothing; return saves and escape closes")
    func keys() async throws {
        let (settings, id, _) = try await open()
        settings.name = "değişti"
        #expect(settings.handleKey(.escape))
        #expect(fixture.model.sessions.sessions[id]?.meta.title == "zsh")

        settings.present(id)
        settings.name = "kaydedildi"
        #expect(settings.handleKey(.return))
        #expect(fixture.model.sessions.sessions[id]?.meta.title == "kaydedildi")
        #expect(!settings.handleKey(.tab))
    }

    @Test("the terminal can be closed from its settings")
    func close() async throws {
        let (settings, id, _) = try await open()
        settings.closeTerminal()
        await fixture.settle()
        #expect(fixture.model.sessions.sessions[id] == nil)
        #expect(settings.sessionID == nil)
    }

    @Test("settings of a terminal that is gone do not open")
    func gone() {
        let settings = TerminalSettingsModel(app: fixture.model)
        settings.present(SessionID(raw: UUID()))
        #expect(settings.sessionID == nil)
    }
}

/// A view that takes the keyboard, standing in for the engine's surface or a text field.
private final class KeyView: NSView {
    override var acceptsFirstResponder: Bool { true }
}

@MainActor
private final class KeySurface: TerminalSurface {
    let view: NSView = KeyView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    var isRenderingPaused = false

    func apply(_ appearance: TerminalAppearance) {}
    func requestImmediateFrame() {}
    func focus() {}
    func performFind(_ action: TerminalFindAction) {}
}

@Suite("Terminal keyboard focus")
@MainActor
struct TerminalFocusTests {
    /// A window with the terminal on the left and another field on the right.
    private struct Scene {
        let window: NSWindow
        let container: TerminalContainerView
        let surface: KeySurface
        let field: KeyView
    }

    private func makeWindow() -> Scene {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered,
            defer: false)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        window.contentView = content
        let container = TerminalContainerView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let field = KeyView(frame: NSRect(x: 420, y: 0, width: 160, height: 400))
        content.addSubview(container)
        content.addSubview(field)
        let surface = KeySurface()
        container.show(surface)
        container.layoutSubtreeIfNeeded()
        return Scene(window: window, container: container, surface: surface, field: field)
    }

    private func click(at point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    @Test("a click on the terminal takes the keyboard back from a field elsewhere in the window")
    func clickFocuses() throws {
        let scene = makeWindow()
        #expect(scene.window.makeFirstResponder(scene.field))

        scene.container.focusTerminalIfClicked(try click(at: NSPoint(x: 200, y: 200), in: scene.window))

        #expect(scene.window.firstResponder === scene.surface.view)
    }

    @Test("a click elsewhere leaves the keyboard where it is")
    func clickElsewhere() throws {
        let scene = makeWindow()
        #expect(scene.window.makeFirstResponder(scene.field))

        scene.container.focusTerminalIfClicked(try click(at: NSPoint(x: 500, y: 200), in: scene.window))

        #expect(scene.window.firstResponder === scene.field)
    }

    @Test("a click on something shown above the terminal does not reach through to it")
    func clickOnOverlay() throws {
        let scene = makeWindow()
        let overlay = KeyView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        scene.window.contentView?.addSubview(overlay)
        #expect(scene.window.makeFirstResponder(scene.field))

        scene.container.focusTerminalIfClicked(try click(at: NSPoint(x: 200, y: 200), in: scene.window))

        #expect(scene.window.firstResponder === scene.field)
    }
}
