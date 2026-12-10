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
}
