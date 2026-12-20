import Foundation

/// The decision log in numbers (ADR-0036 item 11): what the autopilot approved by itself, what it left to the user,
/// what was denied, by group and by rule. Pure: it sees only ``AutopilotDecisionRecord`` values.
public struct AutopilotDecisionSummary: Sendable, Equatable {
    /// Counts of a set of rows.
    public struct Counts: Sendable, Equatable {
        /// All rows.
        public var total = 0
        /// Approved by the assistant (decided by the assistant, outcome approved).
        public var approvedAutomatically = 0
        /// Left to the user by the rules (decided by the policy, outcome left waiting).
        public var asked = 0
        /// Denied, by whoever.
        public var denied = 0

        /// Creates zero counts.
        public init() {}

        mutating func add(_ record: AutopilotDecisionRecord) {
            total += 1
            if record.decidedBy == .assistant, record.outcome == .approved { approvedAutomatically += 1 }
            if record.decidedBy == .policy, record.outcome == .leftWaiting { asked += 1 }
            if record.outcome == .denied { denied += 1 }
        }
    }

    /// The counts of one group.
    public struct GroupEntry: Sendable, Equatable {
        /// The group's internal identifier.
        public var groupID: GroupID
        /// Its counts.
        public var counts: Counts
    }

    /// The number of rows of one rule.
    public struct RuleEntry: Sendable, Equatable {
        /// The rule.
        public var rule: PolicyRule
        /// How many rows.
        public var count: Int
    }

    /// The counts of all rows.
    public var totals: Counts
    /// Per group, most rows first, ties by identifier.
    public var byGroup: [GroupEntry]
    /// Per rule, most rows first, ties by raw value.
    public var byRule: [RuleEntry]
    /// Rows of the `unrestricted` rule set that were approved.
    public var unrestrictedApprovals: Int
    /// Of those, the rows whose shadow (what `safeDevelopment` would have said) was not an approval: "the rules
    /// would have asked this many". A row without a shadow counts as one the rules would have asked.
    public var unrestrictedShadowWouldAsk: Int

    /// Approved by the assistant.
    public var approvedAutomatically: Int { totals.approvedAutomatically }
    /// Left to the user by the rules.
    public var asked: Int { totals.asked }
    /// Denied.
    public var denied: Int { totals.denied }

    /// Summarises rows.
    public init(records: [AutopilotDecisionRecord]) {
        var totals = Counts()
        var groups: [UUID: (GroupID, Counts)] = [:]
        var rules: [PolicyRule: Int] = [:]
        var approvals = 0
        var wouldAsk = 0
        for record in records {
            totals.add(record)
            var entry = groups[record.groupID.raw] ?? (record.groupID, Counts())
            entry.1.add(record)
            groups[record.groupID.raw] = entry
            rules[record.rule, default: 0] += 1
            if record.verdict == .unrestricted, record.outcome == .approved {
                approvals += 1
                if record.shadowAllows != true { wouldAsk += 1 }
            }
        }
        self.totals = totals
        self.byGroup = groups.values.map { GroupEntry(groupID: $0.0, counts: $0.1) }.sorted {
            ($0.counts.total, $1.groupID.raw.uuidString) > ($1.counts.total, $0.groupID.raw.uuidString)
        }
        self.byRule = rules.map { RuleEntry(rule: $0.key, count: $0.value) }.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.rule.rawValue < $1.rule.rawValue
        }
        self.unrestrictedApprovals = approvals
        self.unrestrictedShadowWouldAsk = wouldAsk
    }
}

/// The decision log as a file the user may save (never sent anywhere). The helpers take rows and nothing else:
/// no group name, tab title, account name, directory, command or path can get into the result.
public enum AutopilotDecisionExport {
    /// The rows as pretty JSON: the stored fields only, ISO-8601 timestamps, sorted keys. Session and group
    /// identifiers appear here (and not in the Markdown).
    public static func json(_ records: [AutopilotDecisionRecord]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(records)
    }

    /// The rows as Markdown, in English: the totals, a table per group (groups are "Group 1", "Group 2" in the order
    /// of their first row) and per rule, then every row. It holds metadata only and says so.
    public static func markdown(_ records: [AutopilotDecisionRecord], generatedAt: Date) -> String {
        var ordinals: [UUID: Int] = [:]
        for record in records where ordinals[record.groupID.raw] == nil {
            ordinals[record.groupID.raw] = ordinals.count + 1
        }
        let summary = AutopilotDecisionSummary(records: records)
        var lines = [
            "# Autopilot decisions", "", "Generated: \(DiagnosticReportRenderer.timestamp(generatedAt))", "",
            "This file holds metadata only: times, agent and tool names, rule identifiers and outcomes. It holds "
                + "no commands, paths, prompts, terminal content, group or tab names, account names or directories.",
            "", "## Totals", "", "- Rows: \(summary.totals.total)",
            "- Approved by the autopilot: \(summary.approvedAutomatically)",
            "- Left to the user by the rules: \(summary.asked)", "- Denied: \(summary.denied)",
        ]
        if summary.unrestrictedApprovals > 0 {
            lines.append(
                "- Approved in the unrestricted rule set: \(summary.unrestrictedApprovals), of which the rules "
                    + "would have asked: \(summary.unrestrictedShadowWouldAsk)")
        }
        lines += ["", "## By group", ""]
        if summary.byGroup.isEmpty {
            lines.append("none")
        } else {
            lines += [
                "| Group | Rows | Approved by the autopilot | Left to the user | Denied |", "|---|---|---|---|---|",
            ]
            for entry in summary.byGroup {
                let counts = entry.counts
                lines.append(
                    "| Group \(ordinals[entry.groupID.raw] ?? 0) | \(counts.total) | \(counts.approvedAutomatically) "
                        + "| \(counts.asked) | \(counts.denied) |")
            }
        }
        lines += ["", "## By rule", ""]
        if summary.byRule.isEmpty {
            lines.append("none")
        } else {
            lines += ["| Rule | Rows |", "|---|---|"]
            for entry in summary.byRule { lines.append("| \(entry.rule.rawValue) | \(entry.count) |") }
        }
        lines += ["", "## Rows", ""]
        if records.isEmpty {
            lines.append("none")
        } else {
            lines += [
                "| Time | Group | Agent | Tool | Kind | Rule | Verdict | Decided by | Outcome |",
                "|---|---|---|---|---|---|---|---|---|",
            ]
            for record in records {
                let cells = [
                    DiagnosticReportRenderer.timestamp(record.timestamp), "Group \(ordinals[record.groupID.raw] ?? 0)",
                    record.agent.rawValue, escaped(record.toolName), record.toolKind.rawValue, record.rule.rawValue,
                    record.verdict.rawValue, record.decidedBy.rawValue, record.outcome.rawValue,
                ]
                lines.append("| " + cells.joined(separator: " | ") + " |")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A table cell: a pipe or a backtick of a tool's name must not break the table.
    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "`", with: "'")
    }
}

/// The decision log as the diagnostic bundle sees it: numbers only, by the fixed values of three enums. No row, rule
/// identifier, tool name or internal identifier can be part of it (design §23.1).
public struct DiagnosticDecisionCounts: Sendable, Equatable {
    /// Whether the user keeps a decision log.
    public var isOn: Bool
    /// The number of rows.
    public var total: Int
    /// Rows by what the rules said.
    public var byVerdict: [AutopilotDecisionRecord.Verdict: Int]
    /// Rows by who decided.
    public var byDecider: [AutopilotDecisionRecord.Decider: Int]
    /// Rows by what became of the request.
    public var byOutcome: [AutopilotDecisionRecord.Outcome: Int]

    /// Creates counts.
    public init(
        isOn: Bool, total: Int, byVerdict: [AutopilotDecisionRecord.Verdict: Int] = [:],
        byDecider: [AutopilotDecisionRecord.Decider: Int] = [:],
        byOutcome: [AutopilotDecisionRecord.Outcome: Int] = [:]
    ) {
        self.isOn = isOn
        self.total = total
        self.byVerdict = byVerdict
        self.byDecider = byDecider
        self.byOutcome = byOutcome
    }

    /// Counts the rows. `total` is the number of rows in the store when that is more than the readable ones.
    public init(isOn: Bool, records: [AutopilotDecisionRecord], total: Int? = nil) {
        self.init(isOn: isOn, total: max(total ?? 0, records.count))
        for record in records {
            byVerdict[record.verdict, default: 0] += 1
            byDecider[record.decidedBy, default: 0] += 1
            byOutcome[record.outcome, default: 0] += 1
        }
    }

    /// The lines of the bundle's section: fixed labels, every enum value (zero included), numbers.
    var entries: [DiagnosticReport.Entry] {
        func line<E: CaseIterable & RawRepresentable & Hashable>(_ counts: [E: Int]) -> String
        where E.RawValue == String {
            E.allCases.map { "\($0.rawValue) \(counts[$0] ?? 0)" }.joined(separator: ", ")
        }
        return [
            .init("Recording", isOn ? "on" : "off"), .init("Rows", "\(total)"),
            .init("By verdict", line(byVerdict)), .init("By decider", line(byDecider)),
            .init("By outcome", line(byOutcome)),
        ]
    }
}
