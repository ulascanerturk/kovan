import Foundation
import KovanCore

/// Maps Claude Code hook payloads (hooks reference and status line documentation) to `AgentEvent`s.
///
/// Every field is optional: the CLI changes between versions, and a payload Kovan cannot read must
/// produce fewer events, never an error.
enum ClaudeEventNormalizer {
    static func normalize(_ raw: RawHookEvent) -> [AgentEvent] {
        let payload = (try? JSONSerialization.jsonObject(with: raw.payload)) as? [String: Any] ?? [:]
        switch raw.event {
        case "SessionStart":
            let model = (payload["model"] as? String).map { ModelRef(id: $0, displayName: $0, provider: .anthropic) }
            let source = StartSource(rawValue: payload["source"] as? String ?? "") ?? .unknown
            return [.sessionStarted(agentSessionID: payload["session_id"] as? String, model: model, source: source)]
        case "UserPromptSubmit":
            return [.promptSubmitted(text: payload["prompt"] as? String ?? "")]
        case "PreToolUse":
            return [.toolWillRun(name: toolName(payload), input: toolSummary(payload), call: toolCall(payload))]
        case "PostToolUse":
            return [.toolDidRun(name: toolName(payload), ok: true, call: toolCall(payload))]
        case "PostToolUseFailure":
            return [.toolDidRun(name: toolName(payload), ok: false, call: toolCall(payload))]
        case "PermissionRequest":
            return [.approvalRequested(approvalRequest(payload))]
        case "Notification":
            return notification(payload)
        case "Stop":
            return [.turnCompleted]
        case "StopFailure":
            let parts = [payload["error"] as? String, payload["error_details"] as? String].compactMap { $0 }
            return [.turnFailed(message: parts.isEmpty ? nil : parts.joined(separator: ": "))]
        case "SessionEnd":
            return [.sessionEnded(reason: payload["reason"] as? String)]
        case "PreCompact":
            return [.compacting]
        case "StatusLine":
            return statusLine(payload)
        default:
            return []
        }
    }

    /// The `PermissionRequest` output for a decision. "Allow for this session" is sent as a plain allow:
    /// the session-wide form needs the CLI's `updatedPermissions` shape, which is verified with
    /// recorded fixtures before Kovan writes it.
    static func decisionOutput(for decision: ApprovalDecision, request: RawHookEvent) -> String? {
        guard request.event == "PermissionRequest" else { return nil }
        var body: [String: Any] = ["behavior": decision == .deny ? "deny" : "allow"]
        if decision == .deny {
            body["message"] = "Denied by the user in Kovan."
        }
        let output: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": body]]
        guard let data = try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys]) else { return nil }
        return String(bytes: data, encoding: .utf8)
    }

    // MARK: Pieces

    private static func toolName(_ payload: [String: Any]) -> String {
        payload["tool_name"] as? String ?? "?"
    }

    /// Only what classification needs: the first words of a command and a file extension. Never the
    /// whole command or any file content.
    static func toolSummary(_ payload: [String: Any]) -> ToolInputSummary {
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        let prefix = (input["command"] as? String).map { command in
            command.split(whereSeparator: \.isWhitespace).prefix(3).joined(separator: " ")
        }
        let path = input["file_path"] as? String ?? input["path"] as? String ?? input["notebook_path"] as? String
        let fileExtension = path.map { URL(fileURLWithPath: $0).pathExtension.lowercased() }
        return ToolInputSummary(
            commandPrefix: prefix.map { String($0.prefix(80)) },
            fileExtension: fileExtension.flatMap { $0.isEmpty ? nil : $0 },
            writtenPaths: writtenPaths(tool: payload["tool_name"] as? String ?? "", input: input, path: path)
        )
    }

    /// Tools that write the one file their input names.
    static let writingTools: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit", "write_file", "replace"]

    /// The files a tool is about to write (design §10.2): the file of a writing tool, or the files a
    /// patch names. A tool that only reads names none. The paths stay in memory (§18.3).
    static func writtenPaths(tool: String, input: [String: Any], path: String?) -> [String] {
        var paths: [String] = []
        if writingTools.contains(tool), let path {
            paths = [path]
        } else if tool == "apply_patch" {
            // Codex's patch format names each file on a line of its own. From the documentation; no
            // recorded payload yet — an input of another shape simply names no file.
            let patch = input["input"] as? String ?? input["patch"] as? String ?? input["command"] as? String ?? ""
            for line in patch.split(whereSeparator: \.isNewline) {
                for marker in ["*** Add File: ", "*** Update File: ", "*** Delete File: ", "*** Move to: "]
                where line.hasPrefix(marker) {
                    paths.append(String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces))
                }
            }
        }
        return Array(paths.filter { !$0.isEmpty && $0.count <= 4096 }.prefix(100))
    }

    /// The whole call of a tool event, built like an approval request's so that the two can be compared (design
    /// §12.1); nil when the payload carries no tool input. In memory only.
    private static func toolCall(_ payload: [String: Any]) -> ToolCall? {
        guard payload["tool_input"] is [String: Any] else { return nil }
        return ApprovalToolCall.make(payload, kind: toolKind(toolName(payload)))
    }

    /// The card's one-line command: the shell command, the file path, or the tool's first string argument.
    private static func approvalRequest(_ payload: [String: Any]) -> ApprovalRequest {
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        let command =
            input["command"] as? String ?? input["file_path"] as? String ?? input["url"] as? String
            ?? input.keys.sorted().compactMap { input[$0] as? String }.first ?? ""
        let line = command.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return ApprovalRequest(
            id: payload["tool_use_id"] as? String ?? payload["prompt_id"] as? String ?? payload["session_id"] as? String
                ?? "claude",
            toolName: toolName(payload),
            command: String(line.prefix(400)),
            explanation: (input["description"] as? String).map { String($0.prefix(400)) },
            call: ApprovalToolCall.make(payload, kind: toolKind(toolName(payload)))
        )
    }

    /// Tool name → kind. Bash, Edit, Write, Read and WebFetch are backed by the recorded fixtures of
    /// `claude-code/2.1.353`; the other names come from the Claude Code documentation. Anything not
    /// listed is `.other`, never a guess.
    private static let toolKinds: [String: ToolKind] = [
        "Bash": .shell,
        "Read": .read, "Grep": .read, "Glob": .read, "LS": .read, "NotebookRead": .read,
        "Edit": .edit, "Write": .edit, "MultiEdit": .edit, "NotebookEdit": .edit,
        "WebFetch": .network, "WebSearch": .network,
    ]

    static func toolKind(_ name: String) -> ToolKind {
        if name.hasPrefix("mcp__") { return .mcp }
        return toolKinds[name] ?? .other
    }

    private static func notification(_ payload: [String: Any]) -> [AgentEvent] {
        let message = payload["message"] as? String
        switch payload["notification_type"] as? String {
        case "permission_prompt":
            // Fallback for sessions whose PermissionRequest hook did not fire: no tool details here.
            let request = ApprovalRequest(
                id: payload["session_id"] as? String ?? "claude", toolName: "", command: message ?? "")
            return [.approvalRequested(request)]
        case "idle_prompt", "agent_needs_input", "elicitation_dialog", "elicitation_url_dialog":
            return [.awaitingInput(message: message)]
        default:
            guard let message, !message.isEmpty else { return [] }
            return [.notification(title: payload["title"] as? String, body: message)]
        }
    }

    private static func statusLine(_ payload: [String: Any]) -> [AgentEvent] {
        var events: [AgentEvent] = []
        if let model = payload["model"] as? [String: Any], let id = model["id"] as? String {
            let name = model["display_name"] as? String ?? id
            events.append(.modelChanged(ModelRef(id: id, displayName: name, provider: .anthropic)))
        }
        let window = payload["context_window"] as? [String: Any] ?? [:]
        let cost = payload["cost"] as? [String: Any] ?? [:]
        let usage = ContextUsage(
            usedTokens: (window["total_input_tokens"] as? NSNumber)?.intValue,
            windowTokens: (window["context_window_size"] as? NSNumber)?.intValue,
            usedPercent: (window["used_percentage"] as? NSNumber)?.doubleValue,
            costUSD: (cost["total_cost_usd"] as? NSNumber)?.doubleValue
        )
        if usage.usedTokens != nil || usage.windowTokens != nil || usage.usedPercent != nil || usage.costUSD != nil {
            events.append(.contextUpdated(usage))
        }
        if let limits = accountUsage(payload["rate_limits"] as? [String: Any]) {
            events.append(.accountUsageUpdated(limits))
        }
        return events
    }

    /// `rate_limits` is present only for subscription and gateway sessions, after the first response.
    ///
    /// Every window under it is taken, not only the documented `five_hour`, `seven_day` and
    /// `spend_limit`: a window narrowed to a model (`seven_day_<model>`) keeps the model as its scope, and
    /// one with a name Kovan does not know is shown under that name.
    ///
    /// The report is partial: the status line has no weekly limit of a single model, which `get_usage` tells
    /// (ADR-0038) and this report must not wipe out. A window that has reset goes by its own time.
    static func accountUsage(_ limits: [String: Any]?) -> AccountUsage? {
        let windows = (limits ?? [:]).compactMap { key, value -> UsageWindow? in
            guard let entry = value as? [String: Any],
                let used = (entry["used_percentage"] as? NSNumber)?.doubleValue
            else { return nil }
            let reset = (entry["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            let (kind, scope) = window(named: key)
            return UsageWindow(kind: kind, usedPercent: used, resetsAt: reset, scope: scope)
        }
        return windows.isEmpty ? nil : AccountUsage(windows: AccountUsage(windows: windows).ordered, isComplete: false)
    }

    /// The kind and scope a key of `rate_limits` stands for.
    static func window(named key: String) -> (UsageWindow.Kind, String?) {
        let known: [(String, UsageWindow.Kind)] = [
            ("five_hour", .fiveHour), ("seven_day", .sevenDay), ("spend_limit", .spendLimit),
        ]
        for (name, kind) in known {
            if key == name { return (kind, nil) }
            if key.hasPrefix(name + "_"), let scope = UsageWindow.cleanScope(String(key.dropFirst(name.count + 1))) {
                return (kind, scope)
            }
        }
        return (.other, key)
    }
}
