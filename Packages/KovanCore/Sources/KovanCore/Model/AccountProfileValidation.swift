import Foundation

/// A problem with an account profile's fields (design appendix D: accounts are told apart by letter, not only by colour).
public enum AccountProfileIssue: Equatable, Sendable {
    /// The display name is empty.
    case emptyName
    /// The badge letter is empty.
    case emptyBadgeLetter
    /// Another profile already uses this badge letter.
    case duplicateBadgeLetter(usedBy: String)
    /// Another profile already has this name.
    case duplicateName
}

extension AccountProfile {
    /// Checks this profile against the others. An empty result means the profile can be saved.
    /// - Parameter others: every existing profile; the one with this profile's own identifier is skipped.
    public func validationIssues(among others: [AccountProfile]) -> [AccountProfileIssue] {
        var issues: [AccountProfileIssue] = []
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { issues.append(.emptyName) }
        if badgeLetter.isEmpty { issues.append(.emptyBadgeLetter) }
        let locale = Locale(identifier: "tr_TR")
        for other in others where other.id != id {
            if !badgeLetter.isEmpty, other.badgeLetter.uppercased(with: locale) == badgeLetter.uppercased(with: locale)
            {
                issues.append(.duplicateBadgeLetter(usedBy: other.displayName))
            }
            if !name.isEmpty,
                other.displayName.compare(name, options: [.caseInsensitive], locale: locale) == .orderedSame
            {
                issues.append(.duplicateName)
            }
        }
        return issues
    }

    /// The first letter of a name, upper-cased with Turkish rules, as a badge suggestion ("ışık" → "I", "istanbul" → "İ").
    public static func suggestedBadgeLetter(for displayName: String) -> String {
        guard let first = displayName.trimmingCharacters(in: .whitespacesAndNewlines).first else { return "" }
        return String(first).uppercased(with: Locale(identifier: "tr_TR"))
    }
}
