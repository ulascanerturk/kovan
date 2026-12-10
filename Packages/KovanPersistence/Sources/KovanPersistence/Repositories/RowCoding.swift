import Foundation
import GRDB

/// Conversions between domain values and the column conventions of schema v1.
///
/// Identifiers are `TEXT` UUID strings (GRDB's own `UUID` encoding is a blob, so it is never used), timestamps
/// are `REAL` seconds since 1970, booleans are `INTEGER`, structured values are JSON `TEXT`.
enum RowCoding {
    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Encodes a value as deterministic JSON text.
    static func json<T: Encodable>(_ value: T) throws -> String {
        let data = try encoder().encode(value)
        guard let text = String(data: data, encoding: .utf8) else {
            throw PersistenceError.invalidArgument(reason: "value is not valid UTF-8 JSON")
        }
        return text
    }

    /// Decodes JSON text read from `column`.
    static func decode<T: Decodable>(_ type: T.Type, from text: String, column: String) throws -> T {
        guard let value = try? JSONDecoder().decode(type, from: Data(text.utf8)) else {
            throw PersistenceError.invalidStoredValue(column: column)
        }
        return value
    }

    /// Parses a UUID string read from `column`.
    static func uuid(_ text: String, column: String) throws -> UUID {
        guard let value = UUID(uuidString: text) else { throw PersistenceError.invalidStoredValue(column: column) }
        return value
    }

    /// Parses a raw-value enum read from `column`.
    static func enumValue<E: RawRepresentable>(_ type: E.Type, _ text: String, column: String) throws -> E
    where E.RawValue == String {
        guard let value = E(rawValue: text) else { throw PersistenceError.invalidStoredValue(column: column) }
        return value
    }

    /// Stored form of a file URL.
    static func path(_ url: URL?) -> String? { url?.path }

    /// Domain form of a stored path.
    static func url(_ path: String?) -> URL? { path.map { URL(fileURLWithPath: $0) } }

    /// Stored form of a date.
    static func seconds(_ date: Date) -> Double { date.timeIntervalSince1970 }

    /// Domain form of a stored timestamp.
    static func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
}
