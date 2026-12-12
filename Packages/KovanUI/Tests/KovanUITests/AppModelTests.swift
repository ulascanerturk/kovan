import Foundation
import KovanCore
import SwiftUI
import Testing

@testable import KovanUI

@Suite("AppModel and workspace")
@MainActor
struct AppModelTests {
    @Test("groups are created in order, renamed, collapsed and removed")
    func groups() {
        let store = WorkspaceStore()
        let first = store.createGroup(name: "ödeme-servisi")
        let second = store.createGroup(name: "altyapı")
        #expect(store.groups.map(\.name) == ["ödeme-servisi", "altyapı"])
        #expect(store.groups.map(\.sortIndex) == [0, 1])

        store.rename(first, to: "  ödeme  ")
        store.rename(second, to: "   ")
        store.toggleCollapsed(second)
        #expect(store.group(first)?.name == "ödeme")
        #expect(store.group(second)?.name == "altyapı")
        #expect(store.group(second)?.isCollapsed == true)

        store.removeGroup(first)
        #expect(store.groups.map(\.id) == [second])
    }

    @Test("the demo workspace mirrors the mockup: order, shortcuts, counts and the account filter")
    func demoWorkspace() throws {
        let fixture = StoreFixture()
        let model = fixture.model
        DemoWorkspace.populate(model)

        #expect(model.workspace.groups.map(\.name).prefix(3) == ["ödeme-servisi", "mobil-uygulama", "altyapı"])
        #expect(model.orderedSessions.map(\.meta.title).first == "Checkout refactor")
        #expect(model.orderedSessions.count == 8)
        #expect(model.visibleSessionCount == 8)
        #expect(model.sessions.runningCount == 3)
        #expect(model.sessions.waitingCount == 1)
        #expect(model.sessions.activeSession?.meta.title == "Checkout refactor")
        #expect(model.activeGroup?.name == "ödeme-servisi")

        let shell = try #require(model.orderedSessions.last)
        #expect(model.shortcutIndex(of: shell.id) == 8)

        let company = try #require(model.accounts.accounts.first)
        model.setAccountFilter(company.id)
        #expect(model.visibleSessionCount == 3)
        // ⌘n follows what the sidebar shows (design §15.2): the hidden shell has none.
        #expect(model.shortcutIndex(of: shell.id) == nil)
        let third = model.visibleOrderedSessions[2]
        #expect(model.shortcutIndex(of: third.id) == 3)

        model.focusSession(at: 3)
        #expect(model.sessions.activeSessionID == third.id)
        model.focusSession(at: 99)
        #expect(model.sessions.activeSessionID == third.id)
    }

    @Test("model names are shortened for narrow places")
    func shortModelNames() {
        let fixture = StoreFixture()
        DemoWorkspace.populate(fixture.model)
        let names = fixture.model.orderedSessions.map(\.meta.shortModelName)
        #expect(names.prefix(4) == ["Opus 5.5", "Sonnet 5.5", "GPT-5", "Gemini 2.5 Pro"])
        #expect(names.last == .some(nil))
    }
}

@Suite("Icons")
struct IconTests {
    @Test("relative commands, implicit line-tos and arcs end where SVG says they end")
    func pathSemantics() {
        // Folder outline: starts at (3,7) and closes; widest point is x = 21.
        let folder = SVGPath.path("M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z")
            .boundingRect
        #expect(abs(folder.minX - 3) < 0.01 && abs(folder.maxX - 21) < 0.01)
        #expect(abs(folder.minY - 5) < 0.01 && abs(folder.maxY - 19) < 0.01)

        // A full circle drawn as two arcs with flags written without separators.
        let circle = SVGPath.path("M11 4a7 7 0 1 0 0 14a7 7 0 1 0 0-14z").boundingRect
        #expect(abs(circle.minX - 4) < 0.05 && abs(circle.maxX - 18) < 0.05)
        #expect(abs(circle.minY - 4) < 0.05 && abs(circle.maxY - 18) < 0.05)

        // Implicit line-tos after a move.
        let chevron = SVGPath.path("M9 6l6 6-6 6").boundingRect
        #expect(chevron == CGRect(x: 9, y: 6, width: 6, height: 12))

        #expect(SVGPath.path("M1 1 nonsense").boundingRect.isEmpty)
    }

    @Test("colours are built from hex values")
    func hexColour() {
        #expect(Color(hex: 0xF2B544) == Color(.sRGB, red: 0xF2 / 255, green: 0xB5 / 255, blue: 0x44 / 255, opacity: 1))
    }
}
