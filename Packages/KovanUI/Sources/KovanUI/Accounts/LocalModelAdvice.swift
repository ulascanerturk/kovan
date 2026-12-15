import Foundation
import KovanAgents
import KovanCore

/// What to tell the user about the context a local model runs with (ADR-0022, 2026-12-15).
///
/// An agent CLI sends a system prompt and tool definitions of tens of thousands of tokens with every
/// request. A model server loads a model with a few thousand unless told otherwise, and the session then
/// fails at its first request. Kovan does not load models; it says what it sees and what to run.
public enum LocalModelAdvice: Equatable, Sendable {
    /// The model is loaded with less context than an agent needs.
    case tooSmall(loaded: Int, command: String?)
    /// The model is not loaded: the server loads it at the first request, with its default context.
    case notLoaded(command: String?)
    /// The server does not say how the model is loaded: the general requirement.
    case general(LocalModelServer.Kind)

    /// The least context an agent session works with, in tokens: above LM Studio's "more than ~25k".
    public static let minimumContext = 32_000
    /// The context the suggested command loads the model with: Ollama's "64k or higher".
    public static let suggestedContext = 65_536

    /// The advice for a model of a server, or nil when the model is loaded with enough context.
    /// - Parameters:
    ///   - modelID: the chosen model; nil or empty gives no advice.
    ///   - models: what the server listed, if it did.
    ///   - kind: the product that serves the models.
    public static func advice(for modelID: String?, in models: [CatalogModel], kind: LocalModelServer.Kind)
        -> LocalModelAdvice?
    {
        guard let modelID, !modelID.isEmpty else { return nil }
        guard let model = models.first(where: { $0.id == modelID }), let isLoaded = model.isLoaded else {
            return .general(kind)
        }
        let command = loadCommand(for: model, kind: kind)
        guard isLoaded else { return .notLoaded(command: command) }
        guard let loaded = model.loadedContextWindow else { return .general(kind) }
        return loaded < minimumContext ? .tooSmall(loaded: loaded, command: command) : nil
    }

    /// The command that loads a model with enough context; nil when the product has none, or the model
    /// cannot hold that much.
    static func loadCommand(for model: CatalogModel, kind: LocalModelServer.Kind) -> String? {
        guard kind == .lmStudio else { return nil }
        let context = min(suggestedContext, model.contextWindow ?? suggestedContext)
        guard context >= minimumContext else { return nil }
        return "lms load \(shellQuoted(model.id)) -c \(context)"
    }

    /// The text of the advice.
    public var text: String {
        switch self {
        case .tooSmall(let loaded, _):
            Strings.format(
                "accounts.local.context.small", loaded.formatted(.number), Self.minimumContext.formatted(.number))
        case .notLoaded:
            Strings.format("accounts.local.context.notLoaded", Self.minimumContext.formatted(.number))
        case .general(.lmStudio):
            Strings.format("accounts.local.context.general.lmStudio", Self.minimumContext.formatted(.number))
        case .general(.ollama):
            Strings.format("accounts.local.context.general.ollama", Self.minimumContext.formatted(.number))
        }
    }

    /// The command to copy, when there is one.
    public var command: String? {
        switch self {
        case .tooSmall(_, let command), .notLoaded(let command): command
        case .general(.ollama): "OLLAMA_CONTEXT_LENGTH=64000 ollama serve"
        case .general(.lmStudio): nil
        }
    }

    /// Whether the advice names a problem that will stop the session, not a general hint.
    public var isWarning: Bool {
        if case .general = self { return false }
        return true
    }

    /// A model identifier as one shell word.
    static func shellQuoted(_ text: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/:@-")
        if text.unicodeScalars.allSatisfy(safe.contains) { return text }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
