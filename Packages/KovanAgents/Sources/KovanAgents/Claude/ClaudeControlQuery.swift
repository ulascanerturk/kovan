import Foundation
import KovanCore

/// The two control requests Kovan sends to Claude Code in its stream-json mode (ADR-0038; Claude Code
/// 2.1.358): `initialize`, whose answer lists the models the account can use, and `get_usage`, the data
/// behind the CLI's `/usage` screen. Neither calls a model. Anthropic marks `get_usage` as experimental:
/// an answer in another shape yields nothing, and what is known stays.
enum ClaudeControlQuery {
    private static let modelsID = "kovan-models"
    private static let usageID = "kovan-usage"

    /// Print mode with requests on standard input. The user's hooks are off — `SessionStart` and
    /// `SessionEnd` would run otherwise —, their MCP servers are not started and no session is recorded.
    static let command = [
        "--print", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
        "--no-session-persistence", "--strict-mcp-config", "--settings", #"{"disableAllHooks":true}"#,
    ]

    private static var initialize: [String: Any] {
        ["type": "control_request", "request_id": modelsID, "request": ["subtype": "initialize"]]
    }

    /// The input that asks for the models.
    static var modelsInput: Data { AgentQuery.lines([initialize]) }

    /// The input that asks for the limits, without the CLI's scan of local transcripts.
    static var usageInput: Data {
        AgentQuery.lines([
            initialize,
            [
                "type": "control_request", "request_id": usageID,
                "request": ["subtype": "get_usage", "skip_behaviors": true] as [String: Any],
            ],
        ])
    }

    static func isModelsAnswer(_ line: Data) -> Bool { answers(line, id: modelsID) }
    static func isUsageAnswer(_ line: Data) -> Bool { answers(line, id: usageID) }

    private static func answers(_ line: Data, id: String) -> Bool {
        AgentQuery.objects(in: line).contains { response($0, id: id) != nil }
    }

    /// The `response` object of a `control_response` line with this identifier, successful or not.
    private static func response(_ object: [String: Any], id: String) -> [String: Any]? {
        guard object["type"] as? String == "control_response", let response = object["response"] as? [String: Any],
            response["request_id"] as? String == id
        else { return nil }
        return response
    }

    private static func payload(in output: Data, id: String) -> [String: Any]? {
        AgentQuery.objects(in: output).lazy.compactMap { response($0, id: id)?["response"] as? [String: Any] }.first
    }

    // MARK: Models

    /// The models of the `initialize` answer, in the CLI's order. An alias (`opus`) stands for the model it
    /// resolves to, so each model is listed once and under its version. The rest of the answer — it names
    /// the account — is not read.
    static func models(in output: Data, catalog: ModelCatalog) -> [CatalogModel] {
        guard let entries = payload(in: output, id: modelsID)?["models"] as? [[String: Any]] else { return [] }
        var seen: Set<String> = []
        return entries.compactMap { entry in
            guard let value = entry["value"] as? String, !value.isEmpty else { return nil }
            var id = (entry["resolvedModel"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? value
            // "Default" without a model behind it is what the pickers' own first entry says.
            if id == "default" { return nil }
            if value.hasSuffix(extendedSuffix), !id.hasSuffix(extendedSuffix) { id += extendedSuffix }
            guard seen.insert(id).inserted else { return nil }
            if let known = catalog.model(id: id)?.model { return known }
            if let name = versionedName(of: id) { return CatalogModel(id: id, display: "Claude \(name)", short: name) }
            let name = (entry["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            return CatalogModel(id: id, display: name, short: name)
        }
    }

    /// The suffix of a model's variant with a million tokens of context.
    private static let extendedSuffix = "[1m]"

    /// "Fable 5.1" for `claude-fable-5-1`, "Haiku 4.5" for `claude-haiku-4-5-20251001`; nil for an identifier
    /// of another form.
    static func versionedName(of id: String) -> String? {
        let isExtended = id.hasSuffix(extendedSuffix)
        let parts = (isExtended ? String(id.dropLast(extendedSuffix.count)) : id).split(separator: "-")
        guard parts.count >= 3, parts[0] == "claude", parts[1].allSatisfy(\.isLetter) else { return nil }
        var numbers = parts.dropFirst(2)
        // A date at the end names the snapshot, not the version.
        if numbers.count > 1, let last = numbers.last, last.count == 8 { numbers = numbers.dropLast() }
        guard numbers.allSatisfy({ $0.count <= 2 && $0.allSatisfy(\.isNumber) }) else { return nil }
        let name = "\(parts[1].capitalized) \(numbers.joined(separator: "."))"
        return isExtended ? "\(name) (1M)" : name
    }

    // MARK: Limits

    /// The limits of the `get_usage` answer: the session and weekly windows of the account and the weekly
    /// ones of single models. Nil when the account has no plan limits or the CLI could not fetch them.
    ///
    /// The report is complete only when it speaks of the models' own windows (`model_scoped`): the CLI
    /// leaves that field out when it answers from its cache, and then nothing known about them may go.
    static func usage(in output: Data) -> AccountUsage? {
        guard let limits = payload(in: output, id: usageID)?["rate_limits"] as? [String: Any] else { return nil }
        let named: [(String, UsageWindow.Kind, String?)] = [
            ("five_hour", .fiveHour, nil), ("seven_day", .sevenDay, nil), ("seven_day_opus", .sevenDay, "Opus"),
            ("seven_day_sonnet", .sevenDay, "Sonnet"),
        ]
        var windows: [String: UsageWindow] = [:]
        for (key, kind, scope) in named {
            guard let window = window(limits[key], kind: kind, scope: scope) else { continue }
            windows[window.id] = window
        }
        let scoped = limits["model_scoped"] as? [[String: Any]]
        for entry in scoped ?? [] {
            // Without a name it would pass for the limit of the whole account.
            guard let name = (entry["display_name"] as? String).flatMap(UsageWindow.cleanScope),
                let window = window(entry, kind: .sevenDay, scope: name)
            else { continue }
            windows[window.id] = window
        }
        guard !windows.isEmpty else { return nil }
        let isComplete = scoped != nil
        return AccountUsage(windows: AccountUsage(windows: Array(windows.values)).ordered, isComplete: isComplete)
    }

    private static func window(_ value: Any?, kind: UsageWindow.Kind, scope: String?) -> UsageWindow? {
        guard let entry = value as? [String: Any],
            let used = (entry["utilization_precise"] as? NSNumber ?? entry["utilization"] as? NSNumber)?.doubleValue
        else { return nil }
        return UsageWindow(
            kind: kind, usedPercent: used, resetsAt: (entry["resets_at"] as? String).flatMap(AgentQuery.time),
            scope: scope)
    }
}
