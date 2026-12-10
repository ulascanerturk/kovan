import Foundation
import KovanCore

/// A `SecretStore` that keeps values in memory, for other packages' tests and for previews.
///
/// Never use it in the shipping app: values live in ordinary process memory.
public final class InMemorySecretStore: SecretStore, CustomStringConvertible, @unchecked Sendable {
    // @unchecked Sendable: `values` is only touched while `lock` is held.
    private let lock = NSLock()
    private var values: [KeychainRef: String]

    /// Creates a store, optionally pre-filled.
    public init(_ initial: [KeychainRef: String] = [:]) {
        self.values = initial
    }

    /// Returns the stored secret, or `nil`.
    public func read(_ ref: KeychainRef) throws -> String? {
        lock.withLock { values[ref] }
    }

    /// Stores a secret, replacing an existing one.
    public func write(_ value: String, for ref: KeychainRef) throws {
        lock.withLock { values[ref] = value }
    }

    /// Removes a secret; removing a missing one is not an error.
    public func delete(_ ref: KeychainRef) throws {
        lock.withLock { values[ref] = nil }
    }

    /// A description that carries no value, only the item count.
    public var description: String { "InMemorySecretStore(\(lock.withLock { values.count }) items)" }
}
