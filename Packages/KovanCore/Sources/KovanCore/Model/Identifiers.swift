import Foundation

/// Identity of a workspace (a window's worth of groups and sessions).
///
/// Typed identifiers keep a `GroupID` from being passed where a `SessionID` is expected.
/// They encode as a bare UUID string, so the stored form is identical to the `TEXT` column.
public struct WorkspaceID: Hashable, Codable, Sendable {
    /// The wrapped UUID.
    public let raw: UUID

    /// Wraps an existing UUID.
    public init(raw: UUID) { self.raw = raw }

    /// Creates a fresh random identifier.
    public init() { self.raw = UUID() }

    /// Decodes from a single UUID string.
    public init(from decoder: any Decoder) throws {
        self.raw = try decoder.singleValueContainer().decode(UUID.self)
    }

    /// Encodes as a single UUID string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// Identity of a tab group (a folder in the sidebar tree).
///
/// Encodes as a bare UUID string.
public struct GroupID: Hashable, Codable, Sendable {
    /// The wrapped UUID.
    public let raw: UUID

    /// Wraps an existing UUID.
    public init(raw: UUID) { self.raw = raw }

    /// Creates a fresh random identifier.
    public init() { self.raw = UUID() }

    /// Decodes from a single UUID string.
    public init(from decoder: any Decoder) throws {
        self.raw = try decoder.singleValueContainer().decode(UUID.self)
    }

    /// Encodes as a single UUID string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// Identity of a terminal session (a tab).
///
/// Encodes as a bare UUID string.
public struct SessionID: Hashable, Codable, Sendable {
    /// The wrapped UUID.
    public let raw: UUID

    /// Wraps an existing UUID.
    public init(raw: UUID) { self.raw = raw }

    /// Creates a fresh random identifier.
    public init() { self.raw = UUID() }

    /// Decodes from a single UUID string.
    public init(from decoder: any Decoder) throws {
        self.raw = try decoder.singleValueContainer().decode(UUID.self)
    }

    /// Encodes as a single UUID string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// Identity of an account profile; also the Keychain account name of its secrets.
///
/// Encodes as a bare UUID string.
public struct AccountID: Hashable, Codable, Sendable {
    /// The wrapped UUID.
    public let raw: UUID

    /// Wraps an existing UUID.
    public init(raw: UUID) { self.raw = raw }

    /// Creates a fresh random identifier.
    public init() { self.raw = UUID() }

    /// Decodes from a single UUID string.
    public init(from decoder: any Decoder) throws {
        self.raw = try decoder.singleValueContainer().decode(UUID.self)
    }

    /// Encodes as a single UUID string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// Identity of a remote machine profile (ADR-0035).
///
/// Encodes as a bare UUID string.
public struct RemoteHostID: Hashable, Codable, Sendable {
    /// The wrapped UUID.
    public let raw: UUID

    /// Wraps an existing UUID.
    public init(raw: UUID) { self.raw = raw }

    /// Creates a fresh random identifier.
    public init() { self.raw = UUID() }

    /// Decodes from a single UUID string.
    public init(from decoder: any Decoder) throws {
        self.raw = try decoder.singleValueContainer().decode(UUID.self)
    }

    /// Encodes as a single UUID string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}
