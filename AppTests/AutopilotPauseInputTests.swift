import AppKit
import Foundation
import KovanCore
import KovanUI
import Testing

@testable import Kovan

/// What the autopilot's pause (F7-UI-02) shows in the assistant's input and in the menu bar.
@Suite("Autopilot pause: input and menu")
@MainActor
struct AutopilotPauseInputTests {
    private func terminal(paused: Bool) -> AutopilotTerminal {
        AutopilotTerminal(
            ref: paused ? "T2" : "T1", title: paused ? "web" : "api", status: .awaitingApproval, directory: "/src",
            isPaused: paused)
    }

    @Test("a paused terminal says paused=\"true\"; the protocol says what that means")
    func pausedAttribute() {
        let block = AssistantRunner.terminalsBlock([terminal(paused: false), terminal(paused: true)])
        let lines = block.split(separator: "\n")
        #expect(lines.first { $0.contains("ref=\"T2\"") }?.contains("paused=\"true\"") == true)
        #expect(lines.first { $0.contains("ref=\"T1\"") }?.contains("paused") == false)
        #expect(AssistantRunner.autopilotProtocol.contains("paused=\"true\""))
        #expect(AssistantRunner.autopilotProtocol.contains("cannot act on it or read it"))
    }

    @Test("the File menu has Stop Autopilot on ⌃⌘. and it goes to the delegate")
    func stopItem() throws {
        let items = MainMenu.fileItems()
        let item = try #require(items.first { $0.title == KovanStrings.text("menu.file.stopAutopilot") })
        #expect(item.keyEquivalent == ".")
        #expect(item.keyEquivalentModifierMask == [.command, .control])
        #expect(item.action == Selector(("stopAutopilot:")))
        #expect(KovanStrings.text("menu.file.stopAutopilot") != "menu.file.stopAutopilot")
    }
}
