import Foundation
import KovanCore

/// Maps Codex CLI hook payloads to `AgentEvent`s.
///
/// The field names come from the public Codex hooks documentation (read 2026-12-09); parts of that page
/// were only available summarised, so every field is optional and a payload Kovan cannot read produces
/// fewer events, never an error. Codex has no status line command and `notify` is not used, so there are
/// no context or usage events.
enum CodexEventNormalizer {
    static func normalize(_ raw: RawHookEvent) -> [AgentEvent] {
        let payload = (try? JSONSerialization.jsonObject(with: raw.payload)) as? [String: Any] ?? [:]
        switch raw.event {
        case "SessionStart":
            let model = (payload["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }.map(modelRef)
            // `fork` has no counterpart in `StartSource` and maps to `.unknown`.
            let source = StartSource(rawValue: payload["source"] as? String ?? "") ?? .unknown
            return [.sessionStarted(agentSessionID: payload["session_id"] as? String, model: model, source: source)]
        case "UserPromptSubmit":
            return [.promptSubmitted(text: payload["prompt"] as? String ?? "")]
        case "PreToolUse":
            return [
                .toolWillRun(
                    name: toolName(payload), input: ClaudeEventNormalizer.toolSummary(payload),
                    call: toolCall(payload))
            ]
        case "PostToolUse":
            return [.toolDidRun(name: toolName(payload), ok: true, call: toolCall(payload))]
        case "PermissionRequest":
            return [.approvalRequested(approvalRequest(payload))]
        case "PreCompact":
            return [.compacting]
        case "Stop":
            return [.turnCompleted]
        case "SessionEnd":
            return [.sessionEnded(reason: payload["reason"] as? String)]
        default:
            return []
        }
    }

    /// The `PermissionRequest` output for a decision (`hookSpecificOutput.decision.behavior`). Codex does
    /// not support `updatedPermissions`, so "allow for this session" is a plain allow.
    static func decisionOutput(for decision: ApprovalDecision, request: RawHookEvent) -> String? {
        ClaudeEventNormalizer.decisionOutput(for: decision, request: request)
    }

    // MARK: Pieces

    /// Uses the catalog's display data when the id is known, else the id itself.
    private static func modelRef(_ id: String) -> ModelRef {
        if let known = try? ModelCatalog.bundled().reference(id: id) { return known }
        return ModelRef(id: id, displayName: id, provider: .openai)
    }

    private static func toolName(_ payload: [String: Any]) -> String {
        payload["tool_name"] as? String ?? "?"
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
            input["command"] as? String ?? input["file_path"] as? String ?? input["path"] as? String
            ?? input.keys.sorted().compactMap { input[$0] as? String }.first ?? ""
        let line = command.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return ApprovalRequest(
            id: payload["tool_use_id"] as? String ?? payload["turn_id"] as? String ?? payload["session_id"] as? String
                ?? "codex",
            toolName: toolName(payload),
            command: String(line.prefix(400)),
            explanation: (input["description"] as? String).map { String($0.prefix(400)) },
            call: ApprovalToolCall.make(payload, kind: toolKind(toolName(payload)))
        )
    }

    /// Tool name → kind. `Bash` is backed by the recorded fixtures of `codex/0.175.0`; `shell`,
    /// `apply_patch` and `mcp__…` come from the Codex documentation. Anything else is `.other`.
    private static let toolKinds: [String: ToolKind] = ["Bash": .shell, "shell": .shell, "apply_patch": .edit]

    static func toolKind(_ name: String) -> ToolKind {
        if name.hasPrefix("mcp__") { return .mcp }
        return toolKinds[name] ?? .other
    }
}
