import Foundation

/// What the `unrestricted` rule set reports instead of deciding: the answer `safeDevelopment` would give.
/// It has no `unrestricted` case, so a shadow can never be one.
public enum PolicyShadow: Sendable, Equatable {
    /// `safeDevelopment` would let the autopilot approve.
    case allow(PolicyRule)
    /// `safeDevelopment` would leave the request to the user.
    case ask(PolicyRule)

    /// The rule behind the shadow.
    public var rule: PolicyRule {
        switch self {
        case .allow(let rule), .ask(let rule): return rule
        }
    }

    /// True for `.allow`.
    public var isAllow: Bool {
        if case .allow = self { return true }
        return false
    }

    /// The shadow as a verdict (`.allow` or `.ask`).
    public var verdict: PolicyVerdict {
        switch self {
        case .allow(let rule): return .allow(rule)
        case .ask(let rule): return .ask(rule)
        }
    }
}

/// The result of ``AutopilotPolicy/evaluate(_:toolName:sessionDirectory:rules:fileSystem:)``.
/// There is no automatic deny.
public enum PolicyVerdict: Sendable, Equatable {
    /// The autopilot may approve.
    case allow(PolicyRule)
    /// The request stays with the user.
    case ask(PolicyRule)
    /// The rules decide nothing; `shadow` is what `safeDevelopment` would have said.
    case unrestricted(shadow: PolicyShadow)

    /// The rule behind the verdict (`free.model-decides` for `unrestricted`).
    public var rule: PolicyRule {
        switch self {
        case .allow(let rule), .ask(let rule): return rule
        case .unrestricted: return .freeModelDecides
        }
    }

    /// True only for `.allow`: the rules themselves let the autopilot approve.
    public var permitsAutomaticApproval: Bool {
        if case .allow = self { return true }
        return false
    }
}

/// What the evaluator needs to know about the disk. It is injected so that the evaluator stays pure.
///
/// The evaluator's safety rests on what a real implementation guarantees. An implementation must:
/// - make `canonicalPath` resolve links in the existing prefix even when the tail does not exist: walk up to the
///   deepest existing ancestor, canonicalise it, append the tail;
/// - resolve `..` physically, after links (`link/..` is the parent of the link's target);
/// - never return its input unchanged because it failed, and never an empty or relative path (the evaluator treats
///   such a result as "outside the project");
/// - return the on-disk spelling of existing components;
/// - use the same function for the session directory and for the paths of a call;
/// - make `digest` follow links and hash what would run (a directory has no digest: nil);
/// - answer `isDirectory` after following links;
/// - never be called on the main actor: the closures block on disk access.
public struct PolicyFileSystem: Sendable {
    /// The absolute path with symbolic links resolved (see the type's guarantees).
    public var canonicalPath: @Sendable (String) -> String
    /// The content digest of a file; nil when it does not exist, is a directory or cannot be read.
    public var digest: @Sendable (String) -> String?
    /// The user's home directory. A project that is the home directory or one of its ancestors is no project:
    /// everything asks.
    public var homeDirectory: String
    /// True for a directory, false for a file, nil when the path does not exist or is unknown. A read is allowed
    /// only for a path known to be a file.
    public var isDirectory: @Sendable (String) -> Bool?

    /// Creates a file system view.
    public init(
        canonicalPath: @escaping @Sendable (String) -> String, digest: @escaping @Sendable (String) -> String?,
        homeDirectory: String, isDirectory: @escaping @Sendable (String) -> Bool?
    ) {
        self.canonicalPath = canonicalPath
        self.digest = digest
        self.homeDirectory = homeDirectory
        self.isDirectory = isDirectory
    }
}
