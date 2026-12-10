import Foundation
import Testing

@testable import KovanCore

@Suite("Account profile validation")
struct AccountProfileValidationTests {
    private func profile(_ name: String, _ letter: String, id: AccountID = AccountID()) -> AccountProfile {
        AccountProfile(
            id: id, displayName: name, badgeLetter: letter, colorToken: "account.teal", provider: .anthropic,
            agent: .claudeCode)
    }

    @Test("a profile with a free name and letter is valid")
    func valid() {
        let others = [profile("Şirket", "Ş"), profile("Kişisel", "K")]
        #expect(profile("OpenAI", "O").validationIssues(among: others).isEmpty)
    }

    @Test("empty fields are reported")
    func empty() {
        #expect(profile("   ", "").validationIssues(among: []) == [.emptyName, .emptyBadgeLetter])
    }

    @Test("a badge letter can be used once, compared with Turkish casing")
    func duplicateLetter() {
        let others = [profile("Şirket", "Ş"), profile("İstanbul", "İ")]
        #expect(profile("Şahsi", "ş").validationIssues(among: others) == [.duplicateBadgeLetter(usedBy: "Şirket")])
        #expect(profile("ikinci", "i").validationIssues(among: others) == [.duplicateBadgeLetter(usedBy: "İstanbul")])
        // Dotless and dotted i are different letters.
        #expect(profile("Isparta", "I").validationIssues(among: others).isEmpty)
    }

    @Test("names are unique without regard to case; editing a profile does not collide with itself")
    func duplicateNameAndSelf() {
        let existing = profile("Şirket", "Ş")
        #expect(profile("şirket", "X").validationIssues(among: [existing]) == [.duplicateName])
        #expect(profile("Şirket", "Ş", id: existing.id).validationIssues(among: [existing]).isEmpty)
    }

    @Test("the suggested badge letter is the first letter in Turkish upper case")
    func suggestion() {
        #expect(AccountProfile.suggestedBadgeLetter(for: "şirket") == "Ş")
        #expect(AccountProfile.suggestedBadgeLetter(for: " istanbul") == "İ")
        #expect(AccountProfile.suggestedBadgeLetter(for: "ışık") == "I")
        #expect(AccountProfile.suggestedBadgeLetter(for: "") == "")
    }
}
