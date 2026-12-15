import Foundation
import Testing

@testable import KovanCore

@Suite("Account usage")
struct AccountUsageTests {
    @Test("percentages are clamped and the most used window is found")
    func windows() {
        let usage = AccountUsage(windows: [
            UsageWindow(kind: .fiveHour, usedPercent: 23.5),
            UsageWindow(kind: .sevenDay, usedPercent: 141),
            UsageWindow(kind: .spendLimit, usedPercent: -3),
        ])
        #expect(usage.windows.map(\.usedPercent) == [23.5, 100, 0])
        #expect(usage.mostUsed?.kind == .sevenDay)
        #expect(AccountUsage(windows: []).mostUsed == nil)
    }

    @Test("usage survives a JSON round trip")
    func roundTrip() throws {
        let usage = AccountUsage(windows: [
            UsageWindow(kind: .fiveHour, usedPercent: 58, resetsAt: Date(timeIntervalSince1970: 1_738_425_600))
        ])
        #expect(try JSONDecoder().decode(AccountUsage.self, from: JSONEncoder().encode(usage)) == usage)
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func later(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }

    @Test("the session limit is the account's five-hour window, however full the others are")
    func session() {
        let usage = AccountUsage(windows: [
            UsageWindow(kind: .sevenDay, usedPercent: 51, scope: "Fable"),
            UsageWindow(kind: .fiveHour, usedPercent: 12, scope: "Fable"),
            UsageWindow(kind: .sevenDay, usedPercent: 22),
            UsageWindow(kind: .fiveHour, usedPercent: 30),
        ])
        #expect(usage.session?.usedPercent == 30)
        #expect(usage.mostUsed?.usedPercent == 51)
        // Without a five-hour window of the account, the fullest one stands in.
        #expect(AccountUsage(windows: [UsageWindow(kind: .spendLimit, usedPercent: 9)]).session?.kind == .spendLimit)
        #expect(AccountUsage(windows: []).session == nil)
    }

    @Test("windows are shown session first, then weekly, the account's before a model's, then the rest")
    func ordered() {
        let usage = AccountUsage(windows: [
            UsageWindow(kind: .other, usedPercent: 1, scope: "monthly"),
            UsageWindow(kind: .spendLimit, usedPercent: 2),
            UsageWindow(kind: .sevenDay, usedPercent: 3, scope: "Opus"),
            UsageWindow(kind: .sevenDay, usedPercent: 4, scope: "Fable"),
            UsageWindow(kind: .sevenDay, usedPercent: 5),
            UsageWindow(kind: .fiveHour, usedPercent: 6),
        ])
        #expect(
            usage.ordered.map(\.id)
                == ["fiveHour", "sevenDay", "sevenDay:Fable", "sevenDay:Opus", "spendLimit", "other:Monthly"])
    }

    @Test("a scope is cleaned before it is shown")
    func scope() {
        #expect(UsageWindow.cleanScope("opus") == "Opus")
        #expect(UsageWindow.cleanScope("sonnet_4") == "Sonnet 4")
        #expect(UsageWindow.cleanScope("GPT-6.2-Sol") == "GPT-6.2-Sol")
        #expect(UsageWindow.cleanScope("<b>x</b>; /Users/ada") == "Bxb Usersada")
        #expect(UsageWindow.cleanScope(" _ ") == nil)
        #expect(UsageWindow.cleanScope(String(repeating: "a", count: 90))?.count == 40)
        #expect(UsageWindow(kind: .sevenDay, usedPercent: 1, scope: "").scope == nil)
    }

    @Test("a share reported for a window that has reset since is not kept")
    func current() {
        let usage = AccountUsage(windows: [
            UsageWindow(kind: .fiveHour, usedPercent: 80, resetsAt: later(-0.1)),
            UsageWindow(kind: .sevenDay, usedPercent: 40, resetsAt: later(30)),
            UsageWindow(kind: .spendLimit, usedPercent: 5),
        ])
        #expect(usage.current(at: now).windows.map(\.kind) == [.sevenDay, .spendLimit])
        #expect(usage.current(at: later(31)).windows.map(\.kind) == [.spendLimit])
    }

    @Test("a complete report replaces what was known and is stamped with when it arrived")
    func completeReport() {
        let known = AccountUsage(windows: [
            UsageWindow(kind: .fiveHour, usedPercent: 10, reportedAt: later(-2)),
            UsageWindow(kind: .sevenDay, usedPercent: 20, scope: "Fable", reportedAt: later(-2)),
        ])
        let merged = known.merging(AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 30)]), at: now)
        #expect(merged.windows == [UsageWindow(kind: .fiveHour, usedPercent: 30, reportedAt: now)])
        #expect(merged.reportedAt == now)
    }

    @Test("a partial report replaces the windows it names, keeps the others and never goes back in time")
    func partialReport() {
        let known = AccountUsage(windows: [
            UsageWindow(kind: .fiveHour, usedPercent: 10, resetsAt: later(1), reportedAt: later(-1)),
            UsageWindow(kind: .sevenDay, usedPercent: 20, resetsAt: later(50), reportedAt: later(-1)),
            UsageWindow(kind: .sevenDay, usedPercent: 90, resetsAt: later(-0.5), scope: "Old", reportedAt: later(-9)),
        ])
        let report = AccountUsage(
            windows: [
                UsageWindow(kind: .fiveHour, usedPercent: 35, resetsAt: later(1), reportedAt: later(-0.2)),
                // An old rollout read late: what is known is newer.
                UsageWindow(kind: .sevenDay, usedPercent: 1, resetsAt: later(50), reportedAt: later(-30)),
            ], isComplete: false)
        let merged = known.merging(report, at: now)
        #expect(merged.windows.map(\.id) == ["fiveHour", "sevenDay"], "the window that reset is gone")
        #expect(merged.windows.map(\.usedPercent) == [35, 20])
        #expect(merged.reportedAt == later(-0.2))
    }

    @Test("a report stored before scopes and partial reports existed still reads")
    func oldJSON() throws {
        let json =
            #"{"windows":[{"kind":"fiveHour","usedPercent":58},{"kind":"sevenDay","usedPercent":41,"resetsAt":0}]}"#
        let usage = try JSONDecoder().decode(AccountUsage.self, from: Data(json.utf8))
        #expect(usage.isComplete && usage.windows.count == 2)
        #expect(usage.windows[0].scope == nil && usage.windows[0].reportedAt == nil)
    }
}
