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

    @Test("the compact form is the session limit, however full the weekly ones are; no report gives nothing")
    func compact() {
        let usage = AccountUsage(windows: [
            UsageWindow(kind: .sevenDay, usedPercent: 51, scope: "Fable"),
            UsageWindow(kind: .fiveHour, usedPercent: 31), UsageWindow(kind: .sevenDay, usedPercent: 72),
        ])

        #expect(UsagePresentation.compact(for: usage, language: "tr")?.kind == .fiveHour)
        #expect(UsagePresentation.compact(for: usage, language: "tr")?.percentText == "%31")
        #expect(UsagePresentation.compact(for: usage, language: "tr")?.level == .normal)
        // An account whose CLI reports no session limit shows its fullest window.
        let weekly = AccountUsage(windows: [UsageWindow(kind: .sevenDay, usedPercent: 72)])
        #expect(UsagePresentation.compact(for: weekly, language: "tr")?.level == .warning)
        // A session limit that has reset since is not shown with its old share.
        let stale = AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 88, resetsAt: later(hours: -1))])
        #expect(UsagePresentation.compact(for: stale, now: now) == nil)
        #expect(UsagePresentation.gauges(for: stale, now: now).isEmpty)
        #expect(UsagePresentation.compact(for: nil) == nil)
        #expect(UsagePresentation.compact(for: AccountUsage(windows: [])) == nil)
        #expect(UsagePresentation.gauges(for: nil).isEmpty)
        #expect(UsagePresentation.gauges(for: usage).map(\.id) == ["fiveHour", "sevenDay", "sevenDay:Fable"])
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

    @Test("a limit is named the way its CLI's own screens name it")
    func titles() {
        let usage = AccountUsage(windows: [
            UsageWindow(kind: .fiveHour, usedPercent: 30), UsageWindow(kind: .sevenDay, usedPercent: 22),
            UsageWindow(kind: .sevenDay, usedPercent: 51, scope: "fable"),
            UsageWindow(kind: .spendLimit, usedPercent: 4), UsageWindow(kind: .other, usedPercent: 1, scope: "bonus"),
        ])
        func titles(_ agent: AgentKind, _ language: String) -> [String] {
            UsagePresentation.gauges(for: usage, agent: agent, now: now, language: language).map(\.title)
        }
        #expect(
            titles(.claudeCode, "tr") == [
                "Geçerli oturum (5 sa)", "Haftalık · tüm modeller", "Haftalık · Fable", "Harcama limiti", "Bonus",
            ])
        #expect(
            titles(.claudeCode, "en") == [
                "Current session (5 h)", "Weekly · all models", "Weekly · Fable", "Spend limit", "Bonus",
            ])
        #expect(titles(.codex, "tr").prefix(3) == ["5 saatlik oturum", "Haftalık", "Haftalık · Fable"])
        #expect(titles(.codex, "en").prefix(2) == ["5-hour session", "Weekly"])
        let gauges = UsagePresentation.gauges(for: usage, agent: .claudeCode, now: now, language: "tr")
        #expect(gauges.map(\.kindLabel) == ["5 sa", "7 gün", "7 gün · Fable", "Harcama", "Bonus"])
        #expect(gauges.map(\.id) == ["fiveHour", "sevenDay", "sevenDay:Fable", "spendLimit", "other:Bonus"])
        #expect(gauges[2].spoken == "Haftalık · Fable, %51")
    }

    @Test("when the newest value was reported: clock time today, the weekday within the week")
    func reported() {
        let usage = AccountUsage(windows: [
            UsageWindow(kind: .fiveHour, usedPercent: 30, reportedAt: later(hours: -0.5)),
            UsageWindow(kind: .sevenDay, usedPercent: 22, reportedAt: later(hours: -26)),
        ])
        #expect(
            UsagePresentation.reportedText(for: usage, now: now, calendar: calendar, language: "tr")
                == "bildirildi 09:30")
        #expect(
            UsagePresentation.reportedText(for: usage, now: now, calendar: calendar, language: "en")
                == "reported 09:30")
        let old = AccountUsage(windows: [UsageWindow(kind: .sevenDay, usedPercent: 22, reportedAt: later(hours: -26))])
        #expect(
            UsagePresentation.reportedText(for: old, now: now, calendar: calendar, language: "tr")
                == "bildirildi Sal 08:00")
        #expect(UsagePresentation.reportedText(for: nil, now: now) == nil)
        #expect(UsagePresentation.reportedText(for: AccountUsage(windows: []), now: now) == nil)
    }
}
