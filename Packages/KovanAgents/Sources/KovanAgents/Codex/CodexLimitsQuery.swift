import Foundation
import KovanCore

/// The account's limits from `codex app-server`, the CLI's JSON Lines interface for other programs
/// (ADR-0038; codex-cli 0.175.0): `account/rateLimits/read`, which calls no model.
enum CodexLimitsQuery {
    static let command = ["app-server"]
    private static let answerID = 2

    static var input: Data {
        AgentQuery.lines([
            [
                "id": 1, "method": "initialize",
                "params": ["clientInfo": ["name": "kovan", "title": "Kovan", "version": "1"]],
            ],
            ["method": "initialized"],
            ["id": answerID, "method": "account/rateLimits/read"],
        ])
    }

    static func isAnswer(_ line: Data) -> Bool {
        AgentQuery.objects(in: line).contains(where: isAnswer)
    }

    private static func isAnswer(_ object: [String: Any]) -> Bool {
        object["id"] as? Int == answerID && object["method"] == nil
    }

    /// Every set of limits in the answer; nil for an error (not signed in) or an answer without any.
    static func usage(in output: Data) -> AccountUsage? {
        guard let result = AgentQuery.objects(in: output).first(where: isAnswer)?["result"] as? [String: Any] else {
            return nil
        }
        let byID = (result["rateLimitsByLimitId"] as? [String: Any])?.values.compactMap { $0 as? [String: Any] } ?? []
        let snapshots = byID.isEmpty ? [result["rateLimits"] as? [String: Any]].compactMap { $0 } : byID
        var windows: [String: UsageWindow] = [:]
        for snapshot in snapshots {
            for window in CodexTranscript.limits(rolloutForm(of: snapshot), writtenAt: nil) {
                windows[window.id] = window
            }
        }
        guard !windows.isEmpty else { return nil }
        return AccountUsage(windows: AccountUsage(windows: Array(windows.values)).ordered)
    }

    /// The snapshot under the names a rollout line uses, so both are read by the same rules.
    private static func rolloutForm(of snapshot: [String: Any]) -> [String: Any] {
        var form: [String: Any] = [:]
        form["limit_id"] = snapshot["limitId"] as? String
        form["limit_name"] = snapshot["limitName"] as? String
        for slot in ["primary", "secondary"] {
            guard let window = snapshot[slot] as? [String: Any] else { continue }
            var entry: [String: Any] = [:]
            entry["used_percent"] = window["usedPercent"] as? NSNumber
            entry["window_minutes"] = window["windowDurationMins"] as? NSNumber
            entry["resets_at"] = window["resetsAt"] as? NSNumber
            form[slot] = entry
        }
        return form
    }
}
