import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Usage presentation")
struct UsagePresentationTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2026-12-09 10:00 UTC, a Wednesday.
    private let now = Date(timeIntervalSince1970: 1_796_810_400)

    private func later(hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }

    @Test("colour levels: normal below 70, warning from 70, critical from 90")
    func thresholds() {
        #expect(UsageLevel(percent: 0) == .normal)
        #expect(UsageLevel(percent: 69.4) == .normal)
        #expect(UsageLevel(percent: 70) == .warning)
        #expect(UsageLevel(percent: 89.9) == .warning)
        #expect(UsageLevel(percent: 90) == .critical)
        #expect(UsageLevel(percent: 100) == .critical)
    }

    @Test("a window becomes a gauge with percentage, label and the clock time of the reset (Turkish)")
    func turkishGauge() {
        let window = UsageWindow(kind: .fiveHour, usedPercent: 58, resetsAt: later(hours: 4.5))
        let gauge = UsagePresentation.gauge(window, now: now, calendar: calendar, language: "tr")

        #expect(gauge.percent == 58)
        #expect(gauge.fraction == 0.58)
        #expect(gauge.level == .normal)
        #expect(gauge.kindLabel == "5 sa")
        #expect(gauge.percentText == "%58")
        #expect(gauge.resetText == "sıfırlanma 14:30")
        #expect(gauge.summary == "5 sa · %58 · sıfırlanma 14:30")
    }

    @Test("the same gauge in English")
    func englishGauge() {
        let window = UsageWindow(kind: .fiveHour, usedPercent: 58, resetsAt: later(hours: 4.5))
        let gauge = UsagePresentation.gauge(window, now: now, calendar: calendar, language: "en")

        #expect(gauge.percentText == "58%")
        #expect(gauge.kindLabel == "5 h")
        #expect(gauge.summary == "5 h · 58% · resets 14:30")
    }

    @Test("a reset on another day names the weekday")
    func resetOnAnotherDay() {
        let tr = UsagePresentation.gauge(
            UsageWindow(kind: .sevenDay, usedPercent: 41, resetsAt: later(hours: 28.5)), now: now, calendar: calendar,
            language: "tr")
        let en = UsagePresentation.gauge(
            UsageWindow(kind: .sevenDay, usedPercent: 41, resetsAt: later(hours: 28.5)), now: now, calendar: calendar,
            language: "en")

        #expect(tr.resetText?.contains("14:30") == true)
        #expect(tr.resetText?.contains("Per") == true)
        #expect(en.resetText?.contains("14:30") == true)
        #expect(en.resetText?.contains("Thu") == true)
    }

    @Test("an unknown or past reset time shows no reset text")
    func noReset() {
        let unknown = UsagePresentation.gauge(UsageWindow(kind: .spendLimit, usedPercent: 12), now: now)
        let past = UsagePresentation.gauge(
            UsageWindow(kind: .fiveHour, usedPercent: 12, resetsAt: later(hours: -1)), now: now)

        #expect(unknown.resetText == nil)
        #expect(past.resetText == nil)
    }

    @Test("a gauge takes its level from the used share")
    func levels() {
        #expect(UsagePresentation.gauge(UsageWindow(kind: .fiveHour, usedPercent: 74)).level == .warning)
        #expect(UsagePresentation.gauge(UsageWindow(kind: .fiveHour, usedPercent: 93)).level == .critical)
    }

    @Test("the compact form is the most-used window; no report gives nothing")
    func compact() {
        let usage = AccountUsage(windows: [
            UsageWindow(kind: .fiveHour, usedPercent: 31), UsageWindow(kind: .sevenDay, usedPercent: 72),
        ])

        #expect(UsagePresentation.compact(for: usage, language: "tr")?.kind == .sevenDay)
        #expect(UsagePresentation.compact(for: usage, language: "tr")?.level == .warning)
        #expect(UsagePresentation.compact(for: nil) == nil)
        #expect(UsagePresentation.compact(for: AccountUsage(windows: [])) == nil)
        #expect(UsagePresentation.gauges(for: nil).isEmpty)
        #expect(UsagePresentation.gauges(for: usage).map(\.kind) == [.fiveHour, .sevenDay])
    }

    @Test("context: tokens, percentage, cost and the missing-data state")
    func context() {
        let full = UsagePresentation.context(
            ContextUsage(usedTokens: 124_000, windowTokens: 200_000, usedPercent: 62, costUSD: 1.5), language: "en")
        #expect(full.hasData)
        #expect(full.label == "124K / 200K")
        #expect(full.fraction == 0.62)
        #expect(full.level == .normal)
        #expect(full.costText == "$1.50")

        let percentOnly = UsagePresentation.context(ContextUsage(usedPercent: 91), language: "tr")
        #expect(percentOnly.label == "%91")
        #expect(percentOnly.level == .critical)
        #expect(percentOnly.costText == nil)

        let derived = UsagePresentation.context(ContextUsage(usedTokens: 150_000, windowTokens: 200_000))
        #expect(derived.fraction == 0.75)
        #expect(derived.level == .warning)

        let none = UsagePresentation.context(nil, language: "tr")
        #expect(!none.hasData)
        #expect(none.label == "Veri yok")
        #expect(none.fraction == 0)
        #expect(UsagePresentation.context(nil, language: "en").label == "No data")
    }
}
