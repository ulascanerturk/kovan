import Foundation
import KovanCore

/// One model of the catalog.
public struct CatalogModel: Codable, Sendable, Hashable, Identifiable {
    /// The identifier the CLI understands, for example `claude-opus-5-5`.
    public var id: String
    /// The full name, for example "Claude Opus 5.5".
    public var display: String
    /// The name for narrow places, for example "Opus 5.5".
    public var short: String
    /// Size of the context window in tokens, when known.
    public var contextWindow: Int?
    /// Whether a local model server has the model loaded; nil when the server does not say (ADR-0022).
    public var isLoaded: Bool?
    /// The context length a local model server loaded the model with, in tokens; nil when the model is
    /// not loaded or the server does not say. An agent CLI needs far more than a server's default.
    public var loadedContextWindow: Int?

    /// Creates a catalog entry.
    public init(
        id: String, display: String, short: String, contextWindow: Int? = nil, isLoaded: Bool? = nil,
        loadedContextWindow: Int? = nil
    ) {
        self.id = id
        self.display = display
        self.short = short
        self.contextWindow = contextWindow
        self.isLoaded = isLoaded
        self.loadedContextWindow = loadedContextWindow
    }
}

/// The models offered for selection, per provider (design: "Model kataloğu").
///
/// The catalog is for display and selection only; the CLI is the source of truth. A model the CLI
/// reports that is not in the catalog is still shown, under the name the CLI gave.
public struct ModelCatalog: Sendable, Equatable {
    /// The catalog format version this build reads.
    public static let supportedVersion = 1

    private var modelsByProvider: [ProviderKind: [CatalogModel]]

    /// Creates a catalog from models per provider.
    public init(_ modelsByProvider: [ProviderKind: [CatalogModel]] = [:]) {
        self.modelsByProvider = modelsByProvider
    }

    /// Decodes a catalog from the `models.json` format. Unknown providers are skipped.
    public init(data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.version == Self.supportedVersion else {
            throw CatalogError.unsupportedVersion(file.version)
        }
        var models: [ProviderKind: [CatalogModel]] = [:]
        for (name, entries) in file.providers {
            guard let provider = ProviderKind(rawValue: name) else { continue }
            models[provider] = entries
        }
        modelsByProvider = models
    }

    /// The catalog shipped with the app.
    public static func bundled() throws -> ModelCatalog {
        guard let url = Bundle.module.url(forResource: "models", withExtension: "json") else {
            throw CatalogError.missingResource
        }
        return try ModelCatalog(data: Data(contentsOf: url))
    }

    /// The models of a provider, in catalog order.
    public func models(for provider: ProviderKind) -> [CatalogModel] {
        modelsByProvider[provider] ?? []
    }

    /// The catalog entry of a model identifier.
    public func model(id: String) -> (model: CatalogModel, provider: ProviderKind)? {
        for provider in ProviderKind.allCasesInCatalogOrder {
            if let match = models(for: provider).first(where: { $0.id == id }) {
                return (match, provider)
            }
        }
        return nil
    }

    /// A reference to a catalog model.
    public func reference(id: String) -> ModelRef? {
        model(id: id).map { ModelRef(id: $0.model.id, displayName: $0.model.display, provider: $0.provider) }
    }

    /// The short name for a model: from the catalog when the identifier is known, otherwise derived
    /// from the display name the CLI reported.
    public func shortName(id: String?, displayName: String?) -> String? {
        if let id, let known = model(id: id) { return known.model.short }
        return displayName
    }

    /// Returns a catalog with the entries of `overrides` replacing or adding to this one's, per model identifier.
    public func merging(_ overrides: ModelCatalog) -> ModelCatalog {
        var merged = modelsByProvider
        for (provider, entries) in overrides.modelsByProvider {
            var list = merged[provider] ?? []
            for entry in entries {
                if let index = list.firstIndex(where: { $0.id == entry.id }) {
                    list[index] = entry
                } else {
                    list.append(entry)
                }
            }
            merged[provider] = list
        }
        return ModelCatalog(merged)
    }

    private struct File: Decodable {
        var version: Int
        var providers: [String: [CatalogModel]]
    }
}

/// An error from reading the model catalog.
public enum CatalogError: LocalizedError, Equatable {
    /// The catalog was written in a format this build does not read.
    case unsupportedVersion(Int)
    /// The bundled catalog is missing.
    case missingResource

    /// A description of the failure.
    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            "The model catalog has version \(version), which this version of Kovan cannot read."
        case .missingResource: "The bundled model catalog is missing."
        }
    }
}

extension ProviderKind {
    /// Providers in the order the catalog is searched and shown.
    static let allCasesInCatalogOrder: [ProviderKind] = [.anthropic, .openai, .google, .local, .custom]
}
