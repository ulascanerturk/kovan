import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// What the rules screen shows (F7-UI-03): the digests of a file's row and the height its content may take.
@Suite("Autopilot rules screen: presentation")
@MainActor
struct AutopilotRulesViewTests {
    private let approved = "sha256:" + String(repeating: "a1", count: 32)
    private let current = "sha256:" + String(repeating: "b2", count: 32)

    private func row(_ state: AutopilotRulesEditing.FileState, approved: String?) -> String? {
        AutopilotCommandRow.shortDigest(
            of: AutopilotRulesEditing.FileStatus(path: "scripts/gate.sh", approved: approved, state: state))
    }

    @Test("a changed file shows the approved digest and the one that approving again records")
    func changedShowsBoth() {
        #expect(row(.changed(current: current), approved: approved) == "a1a1a1a1a1a1 → b2b2b2b2b2b2")
    }

    @Test("the other states show one digest, twelve hex digits, or none")
    func otherStates() {
        #expect(row(.unchanged, approved: approved) == "a1a1a1a1a1a1")
        #expect(row(.missing, approved: approved) == "a1a1a1a1a1a1")
        #expect(row(.unrecorded(current: current), approved: nil) == "b2b2b2b2b2b2")
        #expect(row(.unusable, approved: nil) == nil)
        // A digest without the prefix is cut the same way.
        #expect(row(.unchanged, approved: "0123456789abcdef") == "0123456789ab")
    }

    @Test("the content is 690 pt tall at most and shrinks with the window, never below 200 pt")
    func contentHeight() {
        #expect(AutopilotRulesView.contentHeight(inWindowOfHeight: 1200) == 690)
        #expect(AutopilotRulesView.contentHeight(inWindowOfHeight: 900) == 690)
        let short = AutopilotRulesView.contentHeight(inWindowOfHeight: 640)
        #expect(short == 640 - KovanMetrics.paletteTopInset - 52 - 52 - 24)
        // Header, content and footer fit below the panel's top inset.
        #expect(KovanMetrics.paletteTopInset + 52 + short + 52 <= 640)
        #expect(AutopilotRulesView.contentHeight(inWindowOfHeight: 300) == 200)
    }
}
