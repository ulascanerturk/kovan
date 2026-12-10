import Foundation
import KovanCore
import Testing

@testable import Kovan

@Suite("Development scenario")
struct DevelopmentScenarioTests {
    @Test("no scenario without the switches")
    func none() {
        #expect(DevelopmentScenario.current([:]) == nil)
        #expect(DevelopmentScenario.current(["KOVAN_AUTOSTART_AGENT": " , "]) == nil)
        #expect(DevelopmentScenario.current(["KOVAN_AUTOSTART_SHELLS": "0"]) == nil)
    }

    @Test("profile names are split and trimmed; the grid defaults to one tab")
    func agents() throws {
        let scenario = try #require(DevelopmentScenario.current(["KOVAN_AUTOSTART_AGENT": "Work, Personal"]))
        #expect(scenario.profileNames == ["Work", "Personal"])
        #expect(scenario.groups == 1)
        #expect(scenario.tabsPerGroup == 1)
        #expect(scenario.shells == 0)
    }

    @Test("a grid is groups x tabs; nonsense keeps the default")
    func grid() throws {
        let grid = try #require(
            DevelopmentScenario.current(["KOVAN_AUTOSTART_AGENT": "A", "KOVAN_AUTOSTART_GRID": "3X4"]))
        #expect(grid.groups == 3)
        #expect(grid.tabsPerGroup == 4)
        for nonsense in ["0x3", "3", "99x99", "axb"] {
            let scenario = try #require(
                DevelopmentScenario.current(["KOVAN_AUTOSTART_AGENT": "A", "KOVAN_AUTOSTART_GRID": nonsense]))
            #expect(scenario.groups == 1 && scenario.tabsPerGroup == 1)
        }
    }

    @Test("the number of shells is clamped")
    func shells() throws {
        #expect(try #require(DevelopmentScenario.current(["KOVAN_AUTOSTART_SHELLS": "12"])).shells == 12)
        #expect(try #require(DevelopmentScenario.current(["KOVAN_AUTOSTART_SHELLS": "5000"])).shells == 100)
        #expect(DevelopmentScenario.current(["KOVAN_AUTOSTART_SHELLS": "-3"]) == nil)
    }

    @Test("the agent kind of the created profiles defaults to Claude Code and can be Codex")
    func kind() throws {
        #expect(try #require(DevelopmentScenario.current(["KOVAN_AUTOSTART_AGENT": "A"])).agent == .claudeCode)
        let codex = try #require(
            DevelopmentScenario.current(["KOVAN_AUTOSTART_AGENT": "A", "KOVAN_AUTOSTART_KIND": "codex"]))
        #expect(codex.agent == .codex)
        let nonsense = try #require(
            DevelopmentScenario.current(["KOVAN_AUTOSTART_AGENT": "A", "KOVAN_AUTOSTART_KIND": "none"]))
        #expect(nonsense.agent == .claudeCode)
    }

    @Test("the assistant's context switch is set only by 0 or 1")
    func assistantContext() throws {
        let base = ["KOVAN_AUTOSTART_AGENT": "A"]
        #expect(try #require(DevelopmentScenario.current(base)).assistantContext == nil)
        let off = base.merging(["KOVAN_ASSISTANT_CONTEXT": "0"]) { $1 }
        #expect(try #require(DevelopmentScenario.current(off)).assistantContext == false)
        let on = base.merging(["KOVAN_ASSISTANT_CONTEXT": "1"]) { $1 }
        #expect(try #require(DevelopmentScenario.current(on)).assistantContext == true)
        let nonsense = base.merging(["KOVAN_ASSISTANT_CONTEXT": "yes"]) { $1 }
        #expect(try #require(DevelopmentScenario.current(nonsense)).assistantContext == nil)
    }

    @Test("short codes of existing accounts to link are split and trimmed")
    func link() throws {
        let scenario = try #require(DevelopmentScenario.current(["KOVAN_AUTOSTART_LINK": "claude-work, claude-home"]))
        #expect(scenario.linkedShortCodes == ["claude-work", "claude-home"])
        #expect(scenario.profileNames.isEmpty)
    }
}
