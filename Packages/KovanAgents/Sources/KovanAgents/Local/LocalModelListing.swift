import Foundation
import KovanCore

/// The model list of a local model server (ADR-0022): where to ask and how to read the answer.
///
/// The answer is untrusted input. Nothing in it is kept except identifiers that look like model names,
/// context lengths and whether a model is loaded.
public enum LocalModelListing {
    /// The most models taken from one answer.
    public static let maximumModels = 500
    /// The longest model identifier taken.
    public static let maximumNameLength = 200
    /// The largest answer read, in bytes.
    public static let maximumBytes = 1_048_576

    /// The paths to ask, in order; the first that answers with models wins.
    ///
    /// Both products serve the OpenAI-style `/v1/models`. LM Studio's own `/api/v0/models` also tells the
    /// kind of each model and its context length, so it is asked first there.
    public static func paths(for kind: LocalModelServer.Kind) -> [String] {
        switch kind {
        case .ollama: ["/v1/models"]
        case .lmStudio: ["/api/v0/models", "/v1/models"]
        }
    }

    /// The models in an answer of the form `{ "data": [ { "id": "…", … } ] }`, in the server's order;
    /// nil when the answer has another shape.
    ///
    /// Left out: embedding models (`"type": "embeddings"`, or — where the answer has no type — an
    /// identifier that contains "embed"), identifiers that are empty, too long or contain control
    /// characters, and repetitions.
    public static func models(from data: Data) -> [CatalogModel]? {
        guard data.count <= maximumBytes,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let entries = root["data"] as? [Any]
        else { return nil }
        var seen = Set<String>()
        var models: [CatalogModel] = []
        for case let entry as [String: Any] in entries {
            guard models.count < maximumModels else { break }
            guard let id = entry["id"] as? String, isAcceptableName(id), !isEmbedding(entry, id: id),
                seen.insert(id).inserted
            else { continue }
            let context = (entry["max_context_length"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            // LM Studio's own listing also says whether the model is loaded, and with how much context.
            let isLoaded = (entry["state"] as? String).map { $0.lowercased() == "loaded" }
            let loaded = (entry["loaded_context_length"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            models.append(
                CatalogModel(
                    id: id, display: id, short: shortName(of: id), contextWindow: context, isLoaded: isLoaded,
                    loadedContextWindow: isLoaded == true ? loaded : nil))
        }
        return models
    }

    /// A model identifier Kovan is willing to show and to pass to a CLI.
    static func isAcceptableName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= maximumNameLength
            && name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
            && name.trimmingCharacters(in: .whitespaces) == name
    }

    private static func isEmbedding(_ entry: [String: Any], id: String) -> Bool {
        if let type = entry["type"] as? String { return type.lowercased().hasPrefix("embedding") }
        return id.lowercased().contains("embed")
    }

    /// The name for narrow places: what follows the publisher (`openai/gpt-oss-20b` → `gpt-oss-20b`).
    public static func shortName(of id: String) -> String {
        guard let slash = id.lastIndex(of: "/") else { return id }
        let name = id[id.index(after: slash)...]
        return name.isEmpty ? id : String(name)
    }
}
