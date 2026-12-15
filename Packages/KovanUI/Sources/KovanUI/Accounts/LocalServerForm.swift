import Foundation
import KovanAgents
import KovanCore
import Observation

/// The part of the account form that describes a model server on this Mac (ADR-0022): which product,
/// at which address, and the model a session starts with.
@MainActor
@Observable
public final class LocalServerForm {
    /// Where the listing of the server's models stands.
    public enum ListState: Equatable {
        /// Not asked yet for the address in the field.
        case idle
        /// The request is under way.
        case loading
        /// The server listed its models.
        case loaded
        /// The server could not be asked or did not answer with a list.
        case failed(LocalModelListError)
    }

    /// The product that serves the models.
    public private(set) var kind = LocalModelServer.Kind.ollama
    /// The text of the address field.
    public private(set) var address = LocalModelServer.Kind.ollama.defaultBaseURL.absoluteString
    /// The model a session starts with: chosen from the list, or typed.
    public private(set) var modelID = ""
    /// The models the server listed.
    public private(set) var models: [CatalogModel] = []
    /// Where the listing stands.
    public private(set) var listState = ListState.idle
    /// The CLI of the profile; Codex reaches a local server only at its default address.
    public private(set) var agent = AgentKind.claudeCode

    @ObservationIgnored private let services: any ProfileServicing
    @ObservationIgnored private var listing: Task<Void, Never>?

    init(services: any ProfileServicing) {
        self.services = services
    }

    /// Whether the address can be changed: Codex has no documented way to use another one.
    public var addressIsEditable: Bool { agent != .codex }

    /// The server the fields describe; nil while the address is not a loopback address of this Mac.
    public var server: LocalModelServer? {
        LocalModelServer.address(from: address).map { LocalModelServer(kind: kind, baseURL: $0) }
    }

    /// The model without surrounding spaces; nil when the field is empty.
    public var chosenModelID: String? {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// What to say about the context the chosen model runs with; nil while there is nothing to say —
    /// no model, or one that is loaded with enough (ADR-0022).
    public var contextAdvice: LocalModelAdvice? {
        guard listState == .loaded || listState == .idle else { return nil }
        return LocalModelAdvice.advice(for: chosenModelID, in: models, kind: kind)
    }

    // MARK: Intents

    /// Chooses the product. An address that was the old product's default becomes the new one's.
    public func setKind(_ kind: LocalModelServer.Kind) {
        guard kind != self.kind else { return }
        let wasDefault = address == self.kind.defaultBaseURL.absoluteString
        self.kind = kind
        if wasDefault || !addressIsEditable { address = kind.defaultBaseURL.absoluteString }
        forgetListing()
        loadModels()
    }

    /// Sets the text of the address field; the models listed for the old address are forgotten.
    public func setAddress(_ text: String) {
        guard addressIsEditable, text != address else { return }
        address = text
        forgetListing()
    }

    /// Sets the model.
    public func setModel(_ id: String) {
        modelID = id
    }

    /// Asks the server for its models; the first one becomes the model when none is chosen yet.
    public func loadModels() {
        listing?.cancel()
        guard let server else {
            models = []
            listState = .failed(.notLoopback)
            return
        }
        listState = .loading
        listing = Task { [services] in
            let result = await services.localModels(on: server)
            guard !Task.isCancelled, self.server == server else { return }
            switch result {
            case .success(let listed):
                models = listed
                listState = .loaded
                if chosenModelID == nil, let first = listed.first { modelID = first.id }
            case .failure(let error):
                models = []
                listState = .failed(error)
            }
        }
    }

    // MARK: For the form

    /// Follows the form's agent; a Codex profile goes back to the default address.
    func setAgent(_ agent: AgentKind) {
        self.agent = agent
        if !addressIsEditable, address != kind.defaultBaseURL.absoluteString {
            address = kind.defaultBaseURL.absoluteString
            forgetListing()
        }
    }

    /// Fills the fields from a profile that is being edited.
    func load(from profile: AccountProfile) {
        agent = profile.agent
        guard let server = profile.localServer else { return }
        kind = server.kind
        address = server.baseURL.absoluteString
        modelID = profile.defaultModelID ?? ""
    }

    private func forgetListing() {
        listing?.cancel()
        models = []
        listState = .idle
    }
}
