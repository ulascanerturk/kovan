import Testing

@testable import KovanUI

@Suite("Palette matcher")
struct PaletteMatcherTests {
    private func match(_ query: String, _ text: String) -> PaletteMatch? {
        PaletteMatcher.match(PaletteQuery(query), in: PaletteText(text))
    }

    private func score(_ query: String, _ text: String) throws -> Int {
        try #require(match(query, text)).score
    }

    @Test("a prefix match beats a word-start match, which beats a match inside a word")
    func prefixWordStartSubsequence() throws {
        let prefix = try score("ode", "ödeme-servisi")
        let wordStart = try score("ode", "Ürün ödeme")
        let inside = try score("ode", "kodex")
        #expect(prefix > wordStart)
        #expect(wordStart > inside)
    }

    @Test("consecutive characters beat scattered ones, and gaps cost")
    func consecutiveAndGaps() throws {
        #expect(try score("son", "Sonnet") > score("son", "Sxoxnx"))
        #expect(try score("ab", "a_b") > score("ab", "axxb"))
        #expect(try score("ab", "axb") > score("ab", "axxxb"))
    }

    @Test("a camel-case hump counts as a word start")
    func humps() throws {
        #expect(try score("vp", "ValidatePayment") > score("vp", "validatepayment"))
    }

    @Test("a query that is not a subsequence does not match")
    func noMatch() {
        #expect(match("xyz", "Checkout refactor") == nil)
        #expect(match("tuo", "out") == nil)
        #expect(match("aaa", "aa") == nil)
    }

    @Test("an empty or blank query matches everything with score 0")
    func emptyQuery() throws {
        let empty = try #require(match("", "anything"))
        #expect(empty.score == 0 && empty.positions.isEmpty && empty.ranges.isEmpty)
        #expect(match("  ", "anything")?.score == 0)
    }

    @Test(
        "Turkish folding: dotted and dotless i, and diacritics, match their plain letters",
        arguments: [
            ("odeme", "ödeme-servisi"), ("sirket", "Şirket"), ("ISIK", "ışık"), ("isik", "IŞIK"),
            ("istanbul", "İstanbul"), ("ISTANBUL", "İstanbul"), ("gunes", "Güneş"), ("cagri", "Çağrı"),
            ("ILK", "ilk"), ("ılık", "ILIK"),
        ])
    func turkishFolding(query: String, text: String) {
        #expect(match(query, text) != nil)
    }

    @Test("matching ignores case and the whitespace of the query")
    func caseAndSpaces() throws {
        #expect(match("CHECKOUT", "checkout refactor") != nil)
        let spaced = try #require(match("claude son", "Claude Sonnet 5.5"))
        #expect(spaced.positions == [0, 1, 2, 3, 4, 5, 7, 8, 9])
    }

    @Test("positions are original character offsets and merge into ranges")
    func positionsAndRanges() throws {
        let result = try #require(match("api", "API testleri"))
        #expect(result.positions == [0, 1, 2])
        #expect(result.ranges == [0..<3])

        let split = try #require(match("ct", "Checkout refactor"))
        // The best alignment takes the word starts of "Checkout" and "refactor"'s t, not an arbitrary pair.
        #expect(split.positions.count == 2)
        #expect(split.ranges.flatMap { Array($0) } == split.positions)

        // Folding keeps offsets: "Ş" is one character at offset 0.
        #expect(try #require(match("sir", "Şirket")).positions == [0, 1, 2])
    }

    @Test("the best alignment is chosen, not the first one")
    func bestAlignment() throws {
        // "so" can match the s of "Claude's"-style text early; the word start of "Sonnet" scores higher.
        let result = try #require(match("son", "as Sonnet"))
        #expect(result.positions == [3, 4, 5])
    }

    @Test("matching is deterministic")
    func deterministic() {
        let first = match("ode", "Önemli ödeme servisi deneme")
        for _ in 0..<5 { #expect(match("ode", "Önemli ödeme servisi deneme") == first) }
    }

    @Test("a thousand items are matched well inside a generous budget")
    func throughput() {
        let texts = (0..<1000).map {
            PaletteText("Oturum numarası \($0) ödeme-servisi Claude Sonnet 5.5 Şirket")
        }
        let query = PaletteQuery("odsrv")
        let clock = ContinuousClock()
        var matched = 0
        let elapsed = clock.measure {
            for text in texts where PaletteMatcher.match(query, in: text) != nil { matched += 1 }
        }
        #expect(matched == 1000)
        // The design target is 2 ms per keystroke in a release build; this debug-build bound only
        // catches an accidental quadratic blow-up.
        #expect(elapsed < .milliseconds(500))
    }
}
