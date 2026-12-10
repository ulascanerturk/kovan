import Foundation
import KovanCore

/// How close a limit or the context window is to being full; picks the colour of its bar.
enum UsageLevel: Equatable {
    /// Below 70 %: the account's own colour.
    case normal
    /// From 70 %: the honey colour.
    case warning
    /// From 90 %: the failure colour.
    case critical

    /// The level of a used share, 0...100.
    init(percent: Double) {
        switch percent {
        case 90...: self = .critical
        case 70...: self = .warning
        default: self = .normal
        }
    }
}

/// One bar of the accounts section: a limit the CLI reported, ready to draw.
struct UsageGauge: Equatable, Identifiable {
    var id: UsageWindow.Kind { kind }
    let kind: UsageWindow.Kind
    /// 0...1, the filled part of the bar.
    let fraction: Double
    /// The rounded percentage.
    let percent: Int
    let level: UsageLevel
    /// "5 sa", "7 gün", "Harcama".
    let kindLabel: String
    /// "%58".
    let percentText: String
    /// "sıfırlanma 14:30", nil when the reset time is unknown or already past.
    let resetText: String?

    /// "5 sa · %58 · sıfırlanma 14:30".
    var summary: String {
        [kindLabel, percentText, resetText].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The context window of a session, ready to draw.
struct ContextGauge: Equatable {
    /// 0...1; 0 when nothing was reported.
    let fraction: Double
    let level: UsageLevel
    /// False when the CLI reported nothing: the bar is empty and the label says "Veri yok".
    let hasData: Bool
    /// "124K / 200K", "%62", or "Veri yok".
    let label: String
    /// "$1.24" when the CLI reported a cost.
    let costText: String?
}

/// Turns what the CLIs reported into what the inspector and the status bar show.
///
/// Pure functions over `AccountUsage` and `ContextUsage`: no estimates, nothing that was not reported.
enum UsagePresentation {
    /// The bars of an account: one per reported window, in the order the CLI reported them.
    static func gauges(
        for usage: AccountUsage?, now: Date = Date(), calendar: Calendar = .current, language: String? = nil
    ) -> [UsageGauge] {
        (usage?.windows ?? []).map { gauge($0, now: now, calendar: calendar, language: language) }
    }

    /// The bar for one window.
    static func gauge(
        _ window: UsageWindow, now: Date = Date(), calendar: Calendar = .current, language: String? = nil
    ) -> UsageGauge {
        UsageGauge(
            kind: window.kind,
            fraction: window.usedPercent / 100,
            percent: Int(window.usedPercent.rounded()),
            level: UsageLevel(percent: window.usedPercent),
            kindLabel: Strings.text(kindKey(window.kind), language: language),
            percentText: percentText(window.usedPercent, language: language),
            resetText: window.resetsAt.flatMap { resetText($0, now: now, calendar: calendar, language: language) }
        )
    }

    /// The most-used window of an account, for the status bar; nil without a report.
    static func compact(
        for usage: AccountUsage?, now: Date = Date(), calendar: Calendar = .current, language: String? = nil
    ) -> UsageGauge? {
        usage?.mostUsed.map { gauge($0, now: now, calendar: calendar, language: language) }
    }

    /// The context window gauge; `Veri yok` when the CLI reported neither tokens nor a percentage.
    static func context(_ usage: ContextUsage?, language: String? = nil) -> ContextGauge {
        let cost = usage?.costUSD.map { costText($0, language: language) }
        guard let percent = usedPercent(of: usage) else {
            return ContextGauge(
                fraction: 0, level: .normal, hasData: false, label: Strings.text("usage.noData", language: language),
                costText: cost)
        }
        let label: String
        if let used = usage?.usedTokens, let window = usage?.windowTokens {
            label = "\(used / 1000)K / \(window / 1000)K"
        } else {
            label = percentText(percent, language: language)
        }
        let clamped = min(max(percent, 0), 100)
        return ContextGauge(
            fraction: clamped / 100, level: UsageLevel(percent: clamped), hasData: true, label: label, costText: cost)
    }

    private static func usedPercent(of usage: ContextUsage?) -> Double? {
        if let percent = usage?.usedPercent { return percent }
        guard let used = usage?.usedTokens, let window = usage?.windowTokens, window > 0 else { return nil }
        return Double(used) / Double(window) * 100
    }

    // MARK: Formatting

    private static func kindKey(_ kind: UsageWindow.Kind) -> String {
        switch kind {
        case .fiveHour: "usage.window.fiveHour"
        case .sevenDay: "usage.window.sevenDay"
        case .spendLimit: "usage.window.spend"
        }
    }

    static func percentText(_ percent: Double, language: String?) -> String {
        String(format: Strings.text("usage.percent", language: language), Int(percent.rounded()))
    }

    /// The reset time: the clock time on the same day, weekday and time within the week, else day and month.
    static func resetText(_ date: Date, now: Date, calendar: Calendar, language: String?) -> String? {
        guard date > now else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language ?? Strings.language ?? Locale.current.identifier)
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let template: String
        if calendar.isDate(date, inSameDayAs: now) {
            template = "Hm"
        } else if date.timeIntervalSince(now) < 6 * 86_400 {
            template = "EEEHm"
        } else {
            template = "dMMMHm"
        }
        formatter.setLocalizedDateFormatFromTemplate(template)
        return String(format: Strings.text("usage.resets", language: language), formatter.string(from: date))
    }

    private static func costText(_ dollars: Double, language: String?) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: language ?? Strings.language ?? Locale.current.identifier)
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.currencySymbol = "$"
        return formatter.string(from: NSNumber(value: dollars)) ?? String(format: "$%.2f", dollars)
    }
}
