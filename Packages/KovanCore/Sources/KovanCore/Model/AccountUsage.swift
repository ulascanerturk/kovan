import Foundation

/// How much of an account's limits is used, as the agent CLI reports it.
///
/// Kovan shows only what a CLI provides in structured form; it never scrapes a provider's web pages.
public struct AccountUsage: Codable, Sendable, Hashable {
    /// The limits the CLI reported, in the order it reported them.
    public var windows: [UsageWindow]

    /// Creates a usage report.
    public init(windows: [UsageWindow]) {
        self.windows = windows
    }

    /// The window that is closest to its limit, the one worth showing when there is room for one.
    public var mostUsed: UsageWindow? {
        windows.max { $0.usedPercent < $1.usedPercent }
    }
}

/// One limit of an account.
public struct UsageWindow: Codable, Sendable, Hashable {
    /// Which limit this is.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// The rolling five-hour window of a subscription.
        case fiveHour
        /// The rolling seven-day window of a subscription.
        case sevenDay
        /// A spending limit.
        case spendLimit
    }

    /// Which limit this is.
    public var kind: Kind
    /// Share of the limit that is used, 0...100.
    public var usedPercent: Double
    /// When the window starts over, when known.
    public var resetsAt: Date?

    /// Creates a usage window; the percentage is clamped to 0...100.
    public init(kind: Kind, usedPercent: Double, resetsAt: Date? = nil) {
        self.kind = kind
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
    }
}
