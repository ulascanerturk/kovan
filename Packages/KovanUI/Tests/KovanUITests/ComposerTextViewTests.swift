import AppKit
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
}
