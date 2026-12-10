/// Storage of secret values (API keys) behind a ``KeychainRef``.
///
/// Implemented by `KovanSecurity`. A value is read when a session is spawned and handed to the child process
/// environment; callers must not cache it. Implementations never put a value into an error or description.
public protocol SecretStore: Sendable {
    /// Returns the secret for a reference, or `nil` when none is stored.
    func read(_ ref: KeychainRef) throws -> String?

    /// Stores a secret, replacing an existing one.
    func write(_ value: String, for ref: KeychainRef) throws

    /// Removes a secret; removing a missing one is not an error.
    func delete(_ ref: KeychainRef) throws
}
