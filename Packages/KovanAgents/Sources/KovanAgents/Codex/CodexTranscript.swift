import Foundation
import KovanCore

/// The model, the context window and the account's limits of a Codex session, from its rollout file
/// (sdd 14.4).
///
/// `turn_context` lines name the model of a turn; `event_msg` lines of type `token_count` carry
/// `info.last_token_usage.total_tokens` (the tokens of the last request, which is the context in use),
/// `info.model_context_window` and `rate_limits`: the account's `primary` and `secondary` window, each
/// with `used_percent`, `window_minutes` and `resets_at`.
enum CodexTranscript {
    private static let turnMarker = [Data("\"turn_context\"".utf8)]
    private static let tokenMarker = [Data("\"token_count\"".utf8)]

    static func events(from lines: [Data], catalog: ModelCatalog) -> [AgentEvent] {
        var model: String?
        var used: Int?
        var window: Int?
        var reported: [String: UsageWindow] = [:]
        for line in lines {
            if let object = Transcript.object(line, containing: turnMarker), object["type"] as? String == "turn_context"
            {
                if let id = (object["payload"] as? [String: Any])?["model"] as? String, !id.isEmpty { model = id }
            } else if let object = Transcript.object(line, containing: tokenMarker),
                object["type"] as? String == "event_msg",
                let payload = object["payload"] as? [String: Any], payload["type"] as? String == "token_count"
            {
                if let info = payload["info"] as? [String: Any] {
                    if let last = info["last_token_usage"] as? [String: Any],
                        let total = Transcript.integer(last["total_tokens"])
                    {
                        used = total
                    }
                    if let size = Transcript.integer(info["model_context_window"]), size > 0 { window = size }
                }
                let written = (object["timestamp"] as? String).flatMap(Self.time)
                for limit in limits(payload["rate_limits"] as? [String: Any], writtenAt: written) {
                    reported[limit.id] = limit
                }
            }
        }
        var events: [AgentEvent] = []
        if let model {
            events.append(
                .modelChanged(
                    catalog.reference(id: model) ?? ModelRef(id: model, displayName: model, provider: .openai)))
        }
        let knownWindow = window ?? model.flatMap { catalog.model(id: $0)?.model.contextWindow }
        if let usage = Transcript.usage(used: used, window: knownWindow) { events.append(.contextUpdated(usage)) }
        if !reported.isEmpty {
            // One line names one set of limits; what the account's other sessions reported stays known.
            let usage = AccountUsage(windows: Array(reported.values), isComplete: false)
            events.append(.accountUsageUpdated(AccountUsage(windows: usage.ordered, isComplete: false)))
        }
        return events
    }

    // MARK: Limits

    /// The id of the limits every Codex account has; other ids name additional limits.
    private static let accountLimitID = "codex"

    /// The windows of a `rate_limits` object. Only shares and times are read.
    static func limits(_ snapshot: [String: Any]?, writtenAt: Date?) -> [UsageWindow] {
        guard let snapshot else { return [] }
        let id = snapshot["limit_id"] as? String
        let named = (id == nil || id == accountLimitID) ? nil : (snapshot["limit_name"] as? String ?? id)
        return ["primary", "secondary"].compactMap { slot -> UsageWindow? in
            guard let entry = snapshot[slot] as? [String: Any],
                let used = (entry["used_percent"] as? NSNumber)?.doubleValue
            else { return nil }
            let minutes = Transcript.integer(entry["window_minutes"])
            let kind = kind(minutes: minutes, slot: slot)
            var scope = named
            if kind == .other, let minutes {
                scope = [named, duration(minutes: minutes)].compactMap { $0 }.joined(separator: " ")
            }
            return UsageWindow(
                kind: kind, usedPercent: used, resetsAt: reset(entry, writtenAt: writtenAt), scope: scope,
                reportedAt: writtenAt)
        }
    }

    /// Five hours and seven days are told by the window's length, give or take a tenth; a line without a
    /// length is read by position (the first window is the short one).
    private static func kind(minutes: Int?, slot: String) -> UsageWindow.Kind {
        guard let minutes else { return slot == "primary" ? .fiveHour : .sevenDay }
        switch minutes {
        case 270...330: return .fiveHour
        case 9072...11_088: return .sevenDay
        default: return .other
        }
    }

    /// `resets_at` is seconds since 1970; older versions wrote `resets_in_seconds`, counted from the line.
    private static func reset(_ entry: [String: Any], writtenAt: Date?) -> Date? {
        if let at = (entry["resets_at"] as? NSNumber)?.doubleValue, at > 0 { return Date(timeIntervalSince1970: at) }
        if let seconds = (entry["resets_in_seconds"] as? NSNumber)?.doubleValue, let writtenAt {
            return writtenAt.addingTimeInterval(seconds)
        }
        return nil
    }

    private static func duration(minutes: Int) -> String {
        minutes % 1440 == 0 ? "\(minutes / 1440)d" : (minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes)m")
    }

    private static func time(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
