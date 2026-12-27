import Foundation

/// How much of an account's limits is used, as the agent CLI reports it.
///
/// Kovan shows only what a CLI provides in structured form — by itself while a session runs, or asked for it
/// (ADR-0038); it never scrapes a provider's web pages and never asks a provider itself.
public struct AccountUsage: Codable, Sendable, Hashable {
    /// The limits the CLI reported.
    public var windows: [UsageWindow]
    /// Whether the report names every limit of the account, as the answer to a query does (ADR-0038). A
    /// partial report is merged into what is known: a Codex rollout line carries one set of limits at a
    /// time, and Claude Code's status line leaves out the weekly limits of single models.
    public var isComplete: Bool

    /// Creates a usage report.
    public init(windows: [UsageWindow], isComplete: Bool = true) {
        self.windows = windows
        self.isComplete = isComplete
    }

    /// Reads a stored report; one written before `isComplete` existed is a complete one.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        windows = try container.decode([UsageWindow].self, forKey: .windows)
        isComplete = try container.decodeIfPresent(Bool.self, forKey: .isComplete) ?? true
    }

    /// The window that is closest to its limit.
    public var mostUsed: UsageWindow? {
        windows.max { $0.usedPercent < $1.usedPercent }
    }

    /// The session limit — the five-hour window of the whole account — and, where a CLI reports none,
    /// the window closest to its limit: what there is room for in the status bar.
    public var session: UsageWindow? {
        windows.first { $0.kind == .fiveHour && $0.scope == nil } ?? mostUsed
    }

    /// When the newest of the windows was reported.
    public var reportedAt: Date? {
        windows.compactMap(\.reportedAt).max()
    }

    /// The windows in the order they are shown: the session limit, the weekly limit of the whole
    /// account, the weekly limits of single models, the spending limit, then whatever else was reported.
    public var ordered: [UsageWindow] {
        windows.sorted { ($0.kind.order, $0.scope ?? "") < ($1.kind.order, $1.scope ?? "") }
    }

    /// The report without the windows that have started over since: a share reported for a window that
    /// has reset says nothing about the new one.
    public func current(at now: Date) -> AccountUsage {
        AccountUsage(windows: windows.filter { $0.resetsAt.map { $0 > now } ?? true }, isComplete: isComplete)
    }

    /// What is known after `report` arrived at `now`.
    ///
    /// Windows without a time of their own are stamped `now`. A complete report replaces everything; a
    /// partial one replaces the windows it names, unless what is known about one is newer (an old rollout
    /// read late), and keeps the rest. Windows that have reset are dropped.
    public func merging(_ report: AccountUsage, at now: Date) -> AccountUsage {
        let stamped = report.windows.map { window -> UsageWindow in
            var window = window
            if window.reportedAt == nil { window.reportedAt = now }
            return window
        }
        guard !report.isComplete else { return AccountUsage(windows: stamped).current(at: now) }
        var known = Dictionary(windows.map { ($0.id, $0) }) { _, newer in newer }
        for window in stamped {
            if let old = known[window.id]?.reportedAt, let new = window.reportedAt, old > new { continue }
            known[window.id] = window
        }
        return AccountUsage(windows: Array(known.values)).current(at: now).sortedForStorage()
    }

    private func sortedForStorage() -> AccountUsage {
        AccountUsage(windows: ordered, isComplete: isComplete)
    }
}

/// One limit of an account.
public struct UsageWindow: Codable, Sendable, Hashable, Identifiable {
    /// Which limit this is.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// The rolling five-hour window of a subscription: the session limit.
        case fiveHour
        /// The rolling seven-day window of a subscription.
        case sevenDay
        /// A spending limit.
        case spendLimit
        /// A limit the CLI reported that Kovan has no name for; ``UsageWindow/scope`` carries the CLI's.
        case other

        fileprivate var order: Int {
            switch self {
            case .fiveHour: 0
            case .sevenDay: 1
            case .spendLimit: 2
            case .other: 3
            }
        }
    }

    /// Which limit this is.
    public var kind: Kind
    /// Share of the limit that is used, 0...100.
    public var usedPercent: Double
    /// When the window starts over, when known.
    public var resetsAt: Date?
    /// What the limit is narrowed to — a model ("Opus") or a named limit of the provider — or nil for a
    /// limit of the whole account. For ``Kind/other`` it is the CLI's name of the limit.
    public var scope: String?
    /// When the CLI reported this value; set when the report is taken in, if the CLI gave no time.
    public var reportedAt: Date?

    /// Identifies the limit among an account's: its kind and scope.
    public var id: String { scope.map { "\(kind.rawValue):\($0)" } ?? kind.rawValue }

    /// Creates a usage window; the percentage is clamped to 0...100.
    public init(
        kind: Kind, usedPercent: Double, resetsAt: Date? = nil, scope: String? = nil, reportedAt: Date? = nil
    ) {
        self.kind = kind
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
        self.scope = scope.flatMap(Self.cleanScope)
        self.reportedAt = reportedAt
    }

    /// A scope as it may be shown: letters, digits and ` .-` only, at most 40 characters, words
    /// capitalised (`opus` → `Opus`, `sonnet_4` → `Sonnet 4`); nil when nothing is left.
    public static func cleanScope(_ raw: String) -> String? {
        let spaced = raw.replacingOccurrences(of: "_", with: " ")
        let kept = String(spaced.unicodeScalars.filter { allowed.contains($0) }.prefix(40))
        let words = kept.split(separator: " ").map { word -> String in
            word.first.map { $0.isLowercase ? $0.uppercased() + word.dropFirst() : String(word) } ?? ""
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    private static let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " .-"))
}
