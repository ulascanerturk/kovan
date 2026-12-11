import Foundation
import KovanCore

/// Why a local model server's list could not be read.
public enum LocalModelListError: Error, Equatable, Sendable {
    /// The address is not a loopback address of this Mac; nothing was sent.
    case notLoopback
    /// Nothing answers at the address: the server is not running, or listens elsewhere.
    case unreachable
    /// The server answered, but not with a list of models.
    case badResponse
}

/// Asks a model server on this Mac for its models (ADR-0022).
///
/// This is the one place in Kovan that makes an HTTP request, and the only one allowed to: the third
/// exception to "no network calls", after the update check and the remote explorer. It sends a `GET` to a
/// loopback address and nothing else — no prompt, no file, no account data. The session keeps nothing
/// (no cache, cookies or credentials), uses no proxy, follows no redirect and gives up after three
/// seconds; the answer is read up to ``LocalModelListing/maximumBytes``.
public struct LocalModelClient: Sendable {
    private let makeConfiguration: @Sendable () -> URLSessionConfiguration

    /// Creates the client.
    public init() {
        self.init(makeConfiguration: Self.configuration)
    }

    /// Creates a client whose sessions use another configuration; tests answer the requests themselves.
    init(makeConfiguration: @escaping @Sendable () -> URLSessionConfiguration) {
        self.makeConfiguration = makeConfiguration
    }

    /// A session configuration that keeps nothing and reaches nothing but the address it is given.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.connectionProxyDictionary = [:]
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 6
        return configuration
    }

    /// The models the server lists. An address that is not loopback is refused before anything is sent.
    public func models(on server: LocalModelServer) async -> Result<[CatalogModel], LocalModelListError> {
        guard server.isLoopback else { return .failure(.notLoopback) }
        let session = URLSession(configuration: makeConfiguration())
        defer { session.invalidateAndCancel() }
        var answered = false
        for path in LocalModelListing.paths(for: server.kind) {
            guard let url = URL(string: path, relativeTo: server.baseURL)?.absoluteURL,
                LocalModelServer.isLoopback(server.baseURL), url.host == server.baseURL.host
            else { return .failure(.notLoopback) }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            // The placeholder the server's own guide uses; LM Studio and Ollama ignore it.
            request.setValue("Bearer \(server.kind.placeholderToken)", forHTTPHeaderField: "Authorization")
            switch await body(of: request, in: session) {
            case .unreachable:
                return .failure(.unreachable)
            case .refused:
                answered = true
            case .body(let data):
                answered = true
                if let models = LocalModelListing.models(from: data), !models.isEmpty { return .success(models) }
            }
        }
        return .failure(answered ? .badResponse : .unreachable)
    }

    private enum Answer {
        case body(Data)
        /// The server answered with something that is not a usable body: another status, too much data.
        case refused
        case unreachable
    }

    /// The body of a `200` answer, read up to the size limit.
    private func body(of request: URLRequest, in session: URLSession) async -> Answer {
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects())
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return .refused }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > LocalModelListing.maximumBytes { return .refused }
            }
            return .body(data)
        } catch {
            return .unreachable
        }
    }
}

/// Refuses every redirect: an answer that points elsewhere is not followed off this Mac.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
