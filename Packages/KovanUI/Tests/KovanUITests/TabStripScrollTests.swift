import AppKit
import KovanCore
import SwiftUI
import Testing

@testable import KovanUI

@Suite("Scrolling the tab strip", .timeLimit(.minutes(1)))
@MainActor
struct TabStripScrollTests {
    private let home = FileManager.default.temporaryDirectory

    /// The strip of one group with shell tabs, laid out in a window 800 points wide.
    private struct Strip {
        let fixture: StoreFixture
        let group: GroupID
        let shells: [SessionID]
        let window: NSWindow
        let host: NSView
        let scrollView: NSScrollView
        let wheel: HorizontalWheelView

        var offset: CGFloat { scrollView.contentView.bounds.origin.x }
        /// The offset at which the last tab is in view.
        var end: CGFloat { (scrollView.documentView?.frame.width ?? 0) - scrollView.contentView.bounds.width }
    }

    private func strip(shells count: Int) async throws -> Strip {
        let fixture = StoreFixture()
        let group = fixture.model.newGroup(named: "proje")
        var ids: [SessionID] = []
        for _ in 0..<count {
            ids.append(try await fixture.model.sessions.openShell(in: group, cwd: home))
        }
        fixture.model.sessions.focus(try #require(ids.first))
        let size = NSRect(x: 0, y: 0, width: 800, height: KovanMetrics.tabStripHeight)
        let host = NSHostingView(rootView: TabStripView().environment(fixture.model).frame(width: size.width))
        host.sizingOptions = []
        let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(await eventually { find(HorizontalWheelView.self, in: host)?.enclosingScrollView != nil })
        let wheel = try #require(find(HorizontalWheelView.self, in: host))
        let scrollView = try #require(wheel.enclosingScrollView)
        return Strip(
            fixture: fixture, group: group, shells: ids, window: window, host: host, scrollView: scrollView,
            wheel: wheel)
    }

    private func find<V: NSView>(_ type: V.Type, in view: NSView) -> V? {
        if let match = view as? V { return match }
        return view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }

    /// A turn of a mouse wheel in lines; negative turns towards the user.
    private func turn(vertical: Int32 = 0, horizontal: Int32 = 0) throws -> NSEvent {
        let event = try #require(
            CGEvent(
                scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: vertical, wheel2: horizontal,
                wheel3: 0))
        return try #require(NSEvent(cgEvent: event))
    }

    @Test("tabs that do not fit stay inside the window and can be scrolled")
    func overflowing() async throws {
        let strip = try await strip(shells: 20)
        let frame = strip.scrollView.convert(strip.scrollView.bounds, to: strip.host)
        #expect(frame.minX >= 0)
        // Room is left for the new-tab button and the name of the group.
        #expect(frame.maxX < 760)
        #expect(strip.end > 0)
    }

    @Test("tabs that fit take only their own width, and the wheel is left alone")
    func fitting() async throws {
        let strip = try await strip(shells: 2)
        #expect(strip.scrollView.frame.width < 600)
        #expect(strip.end <= 0)
        #expect(!strip.wheel.handle(try turn(vertical: -3)))
        #expect(strip.offset == 0)
    }

    @Test("a vertical wheel scrolls to the last tab and back, and stops at both ends")
    func wheel() async throws {
        let strip = try await strip(shells: 20)
        #expect(strip.wheel.handle(try turn(vertical: -2)))
        #expect(strip.offset == 2 * HorizontalWheelView.pointsPerLine)
        for _ in 0..<200 { _ = strip.wheel.handle(try turn(vertical: -5)) }
        #expect(abs(strip.offset - strip.end) < 1)
        for _ in 0..<200 { _ = strip.wheel.handle(try turn(vertical: 5)) }
        #expect(strip.offset == 0)
    }

    @Test("a sideways turn stays with the scroll view")
    func sideways() async throws {
        let strip = try await strip(shells: 20)
        #expect(!strip.wheel.handle(try turn(horizontal: -3)))
        #expect(strip.offset == 0)
    }

    @Test("a tab that comes to the front, or is opened, is brought into view")
    func followsFront() async throws {
        let strip = try await strip(shells: 20)
        let model = strip.fixture.model
        model.sessions.focus(try #require(strip.shells.last))
        #expect(await eventually { strip.end > 0 && abs(strip.offset - strip.end) < 1 })
        model.sessions.focus(try #require(strip.shells.first))
        #expect(await eventually { strip.offset == 0 })
        let before = strip.end
        let opened = try await model.sessions.openShell(in: strip.group, cwd: home)
        model.sessions.focus(opened)
        #expect(await eventually { strip.end > before && abs(strip.offset - strip.end) < 1 })
    }

    @Test("the tab in front stays in view when titles grow, until the user scrolls away")
    func followsGrowingTitles() async throws {
        let strip = try await strip(shells: 20)
        let sessions = strip.fixture.model.sessions
        let last = try #require(strip.shells.last)
        sessions.focus(last)
        #expect(await eventually { strip.end > 0 && abs(strip.offset - strip.end) < 1 })
        var before = strip.end
        for id in strip.shells { sessions.rename(id, to: "a much longer title") }
        #expect(await eventually { strip.end > before + 100 && abs(strip.offset - strip.end) < 1 })

        // SwiftUI finishes its own scrolling in the next turn of the main loop; a wheel event never comes earlier.
        try await Task.sleep(for: .milliseconds(20))
        while strip.offset > 0 { #expect(strip.wheel.handle(try turn(vertical: 20))) }
        before = strip.end
        for id in strip.shells { sessions.rename(id, to: "an even longer title than before") }
        #expect(await eventually { strip.end > before })
        try await Task.sleep(for: .milliseconds(100))
        #expect(strip.offset == 0)
    }
}
