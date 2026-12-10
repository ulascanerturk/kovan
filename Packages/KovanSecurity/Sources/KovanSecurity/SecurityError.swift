import Foundation
import Security

/// Failures of the security package. Messages never contain a secret value.
public enum SecurityError: LocalizedError, Equatable, Sendable {
    /// The Keychain rejected an operation; `status` is the `OSStatus` it returned.
    case keychain(status: Int32)
    /// A stored item is not valid UTF-8 text.
    case unreadableValue
    /// The secret cannot be stored, for example because it is empty.
    case invalidValue

    /// A plain-language description.
    public var errorDescription: String? {
        switch self {
        case .keychain(let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
            return "The Keychain could not complete the request (\(detail), code \(status))."
        case .unreadableValue:
            return "The stored secret could not be read."
        case .invalidValue:
            return "The secret cannot be saved because it is empty."
        }
    }
}
