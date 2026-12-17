import Foundation

/// Storage of remote machine profiles (ADR-0035). A profile holds no secret.
public protocol RemoteHostRepository: Sendable {
    /// Returns every profile ordered by `sortIndex`.
    func loadHosts() async throws -> [RemoteHost]

    /// Inserts or updates a profile.
    func upsert(_ host: RemoteHost) async throws

    /// Deletes a profile. Sessions opened with it stay; they can no longer be started again.
    func delete(_ id: RemoteHostID) async throws
}
