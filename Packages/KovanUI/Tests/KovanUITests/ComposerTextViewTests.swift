import AppKit
import KovanCore
import SwiftUI
import Testing

@testable import KovanUI

@Suite("Composer text view")
@MainActor
struct ComposerTextViewTests {
    @Test("return sends and leaves the text alone; esc gives the focus back")
    func keys() {
        let scrollView = ComposerScrollView()
        var events: [String] = []
        scrollView.textView.onSend = { events.append("send") }
        scrollView.textView.onEscape = { events.append("escape") }
        scrollView.textView.string = "hello"

        // No shift key is held in a test run: this is a plain return.
        scrollView.textView.insertNewline(nil)
        scrollView.textView.cancelOperation(nil)
        #expect(events == ["send", "escape"])
        #expect(scrollView.textView.string == "hello")
    }

    @Test("the field is as tall as the send button for one line, grows with the text and stops at five lines")
    func growth() {
        let scrollView = ComposerScrollView()
        let width: CGFloat = 600
        func height(lines: Int) -> CGFloat {
            scrollView.textView.string = Array(repeating: "line", count: lines).joined(separator: "\n")
            return scrollView.fittingHeight(forWidth: width)
        }

        #expect(scrollView.fittingHeight(forWidth: width) == KovanMetrics.composerSendSize)
        #expect(height(lines: 1) == KovanMetrics.composerSendSize)
        #expect(height(lines: 2) > height(lines: 1))
        #expect(height(lines: 4) > height(lines: 3))
        #expect(height(lines: 5) > height(lines: 4))
        let capped = height(lines: 5)
        #expect(height(lines: 6) == capped)
        #expect(height(lines: 30) == capped)
    }

    @Test("a long line wraps inside the width and counts as several lines")
    func wrapping() {
        let scrollView = ComposerScrollView()
        scrollView.textView.string = String(repeating: "word ", count: 80)
        #expect(scrollView.fittingHeight(forWidth: 200) > scrollView.fittingHeight(forWidth: 2000))
    }

    @Test("what is typed is not rewritten: no capitalization, autocorrection or substitution")
    func leavesTextAlone() {
        let scrollView = ComposerScrollView()
        let text = "git commit -m \"üçüncü -- satır\"\nüçüncü"
        scrollView.textView.string = text
        #expect(scrollView.textView.string == text)
        #expect(!scrollView.textView.isAutomaticQuoteSubstitutionEnabled)
        #expect(!scrollView.textView.isAutomaticDashSubstitutionEnabled)
        #expect(!scrollView.textView.isAutomaticTextReplacementEnabled)
        #expect(!scrollView.textView.isAutomaticSpellingCorrectionEnabled)
        #expect(scrollView.textView.enabledTextCheckingTypes == 0)
    }

    @Test("in the assistant panel a long wrapped message grows the field, then keeps the insertion point in view")
    func wrappedTextStaysVisible() async throws {
        let fixture = StoreFixture()
        let model = fixture.model
        model.assistantService = FakeAssistantService()
        let profile = AccountProfile(
            id: AccountID(), displayName: "W", badgeLetter: "W", colorToken: "teal", provider: .anthropic,
            agent: .claudeCode)
        model.accounts.save(profile)
        model.selectAssistantAccount(profile.id)
        let host = NSHostingView(rootView: AssistantPanelView().environment(model).frame(width: 300, height: 700))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 700), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let scroll = try #require(Self.composer(in: host))
        window.makeFirstResponder(scroll.textView)

        var heights: [CGFloat] = []
        for round in 0..<12 {
            for word in 0..<6 {
                scroll.textView.insertText("kelime\(round)-\(word) ", replacementRange: scroll.textView.selectedRange())
            }
            try await Task.sleep(for: .milliseconds(40))
            host.layoutSubtreeIfNeeded()
            heights.append(scroll.frame.height)
        }
        #expect(heights[1] > heights[0], "the field grows with a wrapped line")
        #expect(heights.last == heights.max(), "and stops at its largest height")
        let caret = try #require(scroll.textView.layoutManager).boundingRect(
            forGlyphRange: NSRange(location: max(0, scroll.textView.string.utf16.count - 1), length: 1),
            in: try #require(scroll.textView.textContainer))
        // The field scrolls to the insertion point asynchronously, after the last layout pass above.
        let scrolled = await eventually {
            host.layoutSubtreeIfNeeded()
            return scroll.contentView.bounds.origin.y > 0 && scroll.contentView.bounds.maxY >= caret.maxY - 1
        }
        #expect(scrolled, "the field scrolled so the end of the text is in view")
    }

    private static func composer(in view: NSView) -> ComposerScrollView? {
        if let scroll = view as? ComposerScrollView { return scroll }
        return view.subviews.lazy.compactMap { composer(in: $0) }.first
    }
}
