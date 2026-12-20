import Foundation
import Testing

@testable import KovanCore

/// The budget of a tab group (design §15.11, F7-UI-02): which limit is reached, and how it is stored.
@Suite("Autopilot budget")
struct AutopilotBudgetTests {
    @Test("a group starts with 30 automatic turns and 60 minutes")
    func defaults() {
        #expect(AutopilotBudget.default == AutopilotBudget(automaticTurns: 30, minutes: 60))
        #expect(AutopilotGroupRules.default.budget == .default)
        #expect(AutopilotGroupRules() == .default)
    }

    @Test(
        "the limit that is reached",
        arguments: [
            (0, 0.0, nil), (29, 3599.9, nil), (30, 0.0, AutopilotBudget.Limit.turns), (31, 10.0, .turns),
            (0, 3600.0, .time), (5, 4000.0, .time),
            // Both reached: the time is named.
            (30, 3600.0, .time),
        ] as [(Int, Double, AutopilotBudget.Limit?)])
    func exhausted(turns: Int, elapsed: Double, expected: AutopilotBudget.Limit?) {
        #expect(AutopilotBudget.default.exhausted(turns: turns, elapsed: elapsed) == expected)
    }

    @Test("zero means no such limit")
    func unlimited() {
        let none = AutopilotBudget(automaticTurns: 0, minutes: 0)
        #expect(none.exhausted(turns: 100_000, elapsed: 1_000_000) == nil)
        #expect(AutopilotBudget(automaticTurns: 0, minutes: 1).exhausted(turns: 500, elapsed: 59) == nil)
        #expect(AutopilotBudget(automaticTurns: 0, minutes: 1).exhausted(turns: 500, elapsed: 60) == .time)
        #expect(AutopilotBudget(automaticTurns: 2, minutes: 0).exhausted(turns: 2, elapsed: 1_000_000) == .turns)
    }

    @Test("values outside the ranges are brought into them, when created and when decoded")
    func clamped() throws {
        #expect(AutopilotBudget(automaticTurns: -5, minutes: -1) == AutopilotBudget(automaticTurns: 0, minutes: 0))
        #expect(
            AutopilotBudget(automaticTurns: 5000, minutes: 99_999)
                == AutopilotBudget(automaticTurns: 1000, minutes: 1440))
        let decoded = try JSONDecoder().decode(
            AutopilotBudget.self, from: Data(#"{"automaticTurns": -3, "minutes": 100000}"#.utf8))
        #expect(decoded == AutopilotBudget(automaticTurns: 0, minutes: 1440))
    }

    @Test("rules stored before the budget existed get the default budget; a stored budget survives")
    func coding() throws {
        let old = #"{"ruleSet": "safeDevelopment", "commands": [{"text": "swift test"}]}"#
        let rules = try JSONDecoder().decode(AutopilotGroupRules.self, from: Data(old.utf8))
        #expect(rules.ruleSet == .safeDevelopment && rules.commands.count == 1)
        #expect(rules.budget == .default)

        var changed = rules
        changed.budget = AutopilotBudget(automaticTurns: 0, minutes: 15)
        let again = try JSONDecoder().decode(AutopilotGroupRules.self, from: try JSONEncoder().encode(changed))
        #expect(again == changed)
        // A budget with only one key takes the other's default.
        let partial = try JSONDecoder().decode(
            AutopilotGroupRules.self, from: Data(#"{"budget": {"minutes": 5}}"#.utf8))
        #expect(partial.budget == AutopilotBudget(automaticTurns: 30, minutes: 5))
    }

    @Test("the budget does not change what the rules allow")
    func policyUnaffected() {
        let disk = FakeDisk()
        var rules = AutopilotGroupRules(ruleSet: .safeDevelopment)
        let call = ToolCall(kind: .edit, paths: ["/work/dev/proj/a.swift"], workingDirectory: "/work/dev/proj")
        let before = AutopilotPolicy.evaluate(
            call, toolName: "Edit", sessionDirectory: "/work/dev/proj", rules: rules, fileSystem: disk.fileSystem)
        rules.budget = AutopilotBudget(automaticTurns: 1, minutes: 1)
        let after = AutopilotPolicy.evaluate(
            call, toolName: "Edit", sessionDirectory: "/work/dev/proj", rules: rules, fileSystem: disk.fileSystem)
        #expect(before == after)
    }
}
