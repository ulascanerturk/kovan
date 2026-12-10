import Foundation

/// Failures of the persistence layer that are not plain SQLite errors.
///
/// Messages never contain stored user data.
public enum PersistenceError: LocalizedError, Equatable, Sendable {
    /// A stored value could not be turned back into a domain value; `column` names where.
    case invalidStoredValue(column: String)
    /// The row an operation addressed does not exist.
    case notFound(entity: String)
    /// The caller passed a value the store cannot persist.
    case invalidArgument(reason: String)

    /// A plain-language description.
    public var errorDescription: String? {
        switch self {
        case .invalidStoredValue(let column):
            return "The stored value in \"\(column)\" could not be read."
        case .notFound(let entity):
            return "The \(entity) no longer exists."
        case .invalidArgument(let reason):
            return "The value cannot be saved: \(reason)."
        }
    }
}
