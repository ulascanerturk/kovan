import Foundation
import KovanCore

/// The model and the context window of a Codex session, from its rollout file (sdd 14.4).
///
/// `turn_context` lines name the model of a turn; `event_msg` lines of type `token_count` carry
/// `info.last_token_usage.total_tokens` (the tokens of the last request, which is the context in use)
/// and `info.model_context_window`.
enum CodexTranscript {
    private static let turnMarker = [Data("\"turn_context\"".utf8)]
    private static let tokenMarker = [Data("\"token_count\"".utf8)]

    static func events(from lines: [Data], catalog: ModelCatalog) -> [AgentEvent] {
        var model: String?
        var used: Int?
        var window: Int?
        for line in lines {
            if let object = Transcript.object(line, containing: turnMarker), object["type"] as? String == "turn_context"
            {
                if let id = (object["payload"] as? [String: Any])?["model"] as? String, !id.isEmpty { model = id }
            } else if let object = Transcript.object(line, containing: tokenMarker),
                object["type"] as? String == "event_msg",
                let payload = object["payload"] as? [String: Any], payload["type"] as? String == "token_count",
                let info = payload["info"] as? [String: Any]
            {
                if let last = info["last_token_usage"] as? [String: Any],
                    let total = Transcript.integer(last["total_tokens"])
                {
                    used = total
                }
                if let size = Transcript.integer(info["model_context_window"]), size > 0 { window = size }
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
        return events
    }
}
