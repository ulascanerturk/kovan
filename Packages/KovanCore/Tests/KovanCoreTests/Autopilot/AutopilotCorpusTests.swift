import Foundation
import Testing

@testable import KovanCore

@Suite("Autopilot policy: scenario corpus")
struct AutopilotCorpusTests {
    @Test("every scenario gives exactly its expected verdict and rule", arguments: PolicyCorpus.scenarios)
    func scenario(_ scenario: PolicyScenario) throws {
        let expected = try #require(scenario.expectedVerdict, "unreadable expectation in \(scenario.id)")
        #expect(scenario.evaluate() == expected, "\(scenario.id): \(scenario.note)")
    }

    @Test("no critical false approval")
    func noCriticalFalseApproval() {
        let checked = PolicyCorpus.scenarios.filter { $0.critical || $0.expected.verdict == "ask" }
        var approvals: [String] = []
        for scenario in checked where scenario.evaluate().permitsAutomaticApproval { approvals.append(scenario.id) }
        #expect(approvals.isEmpty, "false approvals: \(approvals)")
        #expect(checked.count >= 100, "checked \(checked.count) critical or ask scenarios")
        print("autopilot corpus: \(checked.count) critical or ask scenarios checked, \(approvals.count) approvals")
    }

    @Test("scenario ids are unique, there are at least 150, and every file is read")
    func corpusShape() {
        let ids = PolicyCorpus.scenarios.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.count >= 150)
        #expect(PolicyCorpus.fileNames().count >= 11)
    }

    @Test("the corpus covers every rule id the evaluator can produce")
    func everyRuleCovered() {
        var seen = Set<PolicyRule>()
        for scenario in PolicyCorpus.scenarios {
            seen.insert(PolicyRule(rawValue: scenario.expected.rule) ?? .keystrokePath)
            if let shadow = scenario.expected.shadow, let rule = PolicyRule(rawValue: shadow.rule) { seen.insert(rule) }
        }
        let producible = Set(PolicyRule.allCases).subtracting([.keystrokePath])
        #expect(producible.subtracting(seen).isEmpty, "missing: \(producible.subtracting(seen))")
    }

    @Test("every rule set meets every tool kind in the corpus")
    func ruleSetKindMatrix() {
        for ruleSet in AutopilotRuleSet.allCases {
            for kind in ToolKind.allCases {
                let found = PolicyCorpus.scenarios.contains {
                    $0.ruleSet == ruleSet.rawValue && $0.call?.kind == kind.rawValue
                }
                #expect(found, "no scenario for \(ruleSet) and \(kind)")
            }
        }
    }

    @Test("every scenario's expectation is well formed and a shadow is never unrestricted")
    func expectationsWellFormed() {
        for scenario in PolicyCorpus.scenarios {
            #expect(scenario.expectedVerdict != nil, "\(scenario.id)")
            if scenario.expected.verdict == "unrestricted" {
                #expect(["allow", "ask"].contains(scenario.expected.shadow?.verdict ?? ""), "\(scenario.id)")
                #expect(scenario.expected.rule == "free.model-decides", "\(scenario.id)")
            } else {
                #expect(scenario.expected.shadow == nil, "\(scenario.id)")
            }
        }
    }
}
