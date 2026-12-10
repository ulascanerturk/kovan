import Testing

@testable import KovanCore

@Suite("Turkish text normalization")
struct TextNormalizerTests {
    static let folds: [(input: String, folded: String)] = [
        ("ÇÖKÜYOR", "cokuyor"),
        ("çöküyor", "cokuyor"),
        ("İSTANBUL", "istanbul"),
        ("ISIK ışık", "isik isik"),
        ("ŞĞÜÖÇ şğüöç", "sguoc sguoc"),
        ("Deploy", "deploy"),
        ("I", "i"),
        ("\u{49}\u{307}", "i"),
    ]

    @Test("Turkish letters are folded to ASCII after Turkish-aware lower-casing", arguments: folds)
    func fold(_ item: (input: String, folded: String)) {
        #expect(TextNormalizer.fold(item.input) == item.folded)
    }

    @Test("words are runs of letters and digits")
    func words() {
        #expect(TextNormalizer.words("staging'e ÇIKAR!") == ["staging", "e", "cikar"])
        #expect(TextNormalizer.words("  ") == [])
        #expect(TextNormalizer.words("v2.0-beta") == ["v2", "0", "beta"])
    }

    @Test("every keyword stem of the rule table is already folded")
    func stemsAreFolded() {
        for rule in PurposeSignals.keywordRules {
            for stem in rule.stems + rule.exactWords + rule.stemsUnlessDeploy {
                #expect(TextNormalizer.fold(stem) == stem, "\(stem) is not folded")
            }
        }
    }
}
