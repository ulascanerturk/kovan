import Foundation
import KovanCore

/// The model and the context window of a Claude Code session, from its transcript (sdd 14.4).
///
/// Each assistant message line carries `message.model` and `message.usage`; the tokens in the context
/// are the input of the last one: `input_tokens + cache_creation_input_tokens + cache_read_input_tokens`.
/// Lines of subagents (`isSidechain`) and the CLI's own `<synthetic>` messages are skipped.
enum ClaudeTranscript {
    private static let markers = [Data("\"assistant\"".utf8), Data("\"usage\"".utf8)]

    /// The window when neither the catalog nor the usage says otherwise.
    static let defaultWindow = 200_000
    /// The window of the 1M-context mode, assumed once the context is larger than the default.
    static let extendedWindow = 1_000_000

    static func events(from lines: [Data], catalog: ModelCatalog) -> [AgentEvent] {
        var model: String?
        var used: Int?
        for line in lines {
            guard let object = Transcript.object(line, containing: markers),
                object["type"] as? String == "assistant", object["isSidechain"] as? Bool != true,
                let message = object["message"] as? [String: Any]
            else { continue }
            // The CLI's own messages (errors, interruptions) are not the model's.
            let id = message["model"] as? String
            if id == "<synthetic>" { continue }
            if let id, !id.isEmpty { model = id }
            if let usage = message["usage"] as? [String: Any], let input = Transcript.integer(usage["input_tokens"]) {
                used =
                    input + (Transcript.integer(usage["cache_creation_input_tokens"]) ?? 0)
                    + (Transcript.integer(usage["cache_read_input_tokens"]) ?? 0)
            }
        }
        var events: [AgentEvent] = []
        if let model {
            let reference =
                catalog.reference(id: model) ?? ModelRef(id: model, displayName: model, provider: .anthropic)
            events.append(.modelChanged(reference))
        }
        if let used {
            let known = model.flatMap { catalog.model(id: $0)?.model.contextWindow } ?? defaultWindow
            let window = used > known ? max(known, extendedWindow) : known
            if let usage = Transcript.usage(used: used, window: window) { events.append(.contextUpdated(usage)) }
        }
        return events
    }
}
