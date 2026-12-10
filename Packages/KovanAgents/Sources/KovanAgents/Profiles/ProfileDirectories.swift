import Foundation
import KovanCore

/// The configuration directories of account profiles (design: "Dosya yerleşimi").
///
/// Each profile gets `<base>/<slug>/<agent folder>`, for example `…/profiles/sirket/claude`, which the
/// CLI uses instead of its default directory. The base directory is chosen by the app; nothing here
/// names a location in the user's home.
public struct ProfileDirectories: Sendable {
    /// The directory that holds every profile.
    public let baseDirectory: URL

    /// Creates the locator.
    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    /// The directory for a new profile, not yet created. A numeric suffix avoids an existing directory.
    public func proposedDirectory(displayName: String, agent: AgentKind) -> URL {
        let slug = Self.slug(displayName)
        var candidate = slug
        var counter = 2
        while FileManager.default.fileExists(atPath: baseDirectory.appendingPathComponent(candidate).path) {
            candidate = "\(slug)-\(counter)"
            counter += 1
        }
        return baseDirectory.appendingPathComponent(candidate).appendingPathComponent(Self.folderName(for: agent))
    }

    /// Creates the directory of a profile, readable only by the user. Does nothing when it exists.
    public func create(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Whether a directory lies inside the base directory — the only place Kovan may delete.
    public func contains(_ directory: URL) -> Bool {
        let base = baseDirectory.standardizedFileURL.path
        let path = directory.standardizedFileURL.path
        return path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    /// Deletes the directory of a profile. Only directories inside the base directory are removed.
    /// The caller asks the user first: the directory holds the CLI's sign-in and history.
    public func remove(_ directory: URL) throws {
        guard contains(directory) else { throw ProfileDirectoryError.outsideBaseDirectory(directory.path) }
        try FileManager.default.removeItem(at: directory)
    }

    /// The folder name an agent's configuration lives in.
    public static func folderName(for agent: AgentKind) -> String {
        switch agent {
        case .claudeCode: "claude"
        case .codex: "codex"
        case .geminiCLI: "gemini"
        case .generic, .none: "generic"
        }
    }

    /// A lower-case ASCII directory name for a display name: "Şirket Hesabı" → "sirket-hesabi".
    public static func slug(_ displayName: String) -> String {
        let folded = displayName.lowercased(with: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var result = ""
        for scalar in folded.unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else if !result.hasSuffix("-"), !result.isEmpty {
                result += "-"
            }
        }
        let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "profil" : String(trimmed.prefix(40))
    }
}

/// An error from managing profile directories.
public enum ProfileDirectoryError: LocalizedError, Equatable {
    /// The directory is not inside Kovan's profile directory and was not touched.
    case outsideBaseDirectory(String)

    /// A description of the failure.
    public var errorDescription: String? {
        switch self {
        case .outsideBaseDirectory(let path):
            "The directory \(path) is not a Kovan profile directory and was left alone."
        }
    }
}
