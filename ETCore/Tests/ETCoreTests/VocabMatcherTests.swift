import Testing
@testable import ETCore

@Suite struct VocabMatcherTests {
    private static let common: Set<String> = ["a", "i", "think", "restart", "then", "build", "the", "open"]

    private func matcher(_ terms: [VocabMatcher.Term]) -> VocabMatcher {
        VocabMatcher(terms: terms, isCommonWord: { Self.common.contains($0) })
    }

    private var names: VocabMatcher {
        matcher([
            .init(text: "et-ios", source: .window),
            .init(text: "tmux", source: .custom),
            .init(text: "nam-shub", source: .repo),
            .init(text: "KeyRow.swift", source: .file),
        ])
    }

    // Board #180: a sound-alike over a longer span took the word after a name.

    @Test func aShortWordAfterANameStays() {
        #expect(names.correct("restart et-ios I think", mention: nil) == "restart et-ios I think")
        #expect(names.correct("tmux a", mention: nil) == "tmux a")
    }

    @Test func aLoneDashBesideANameStays() {
        #expect(names.correct("restart et-ios - then build", mention: nil) == "restart et-ios - then build")
        #expect(names.correct("restart - et-ios", mention: nil) == "restart - et-ios")
    }

    @Test func aSoundAlikeTakesNoWordThatAShorterSpanLeavesOut() {
        #expect(names.correct("open nom shub a", mention: nil) == "open nam-shub a")
    }

    // What it did before stays.

    @Test func spokenFormsBecomeTheName() {
        #expect(names.correct("restart et ios", mention: nil) == "restart et-ios")
        #expect(names.correct("restart et dash ios.", mention: nil) == "restart et-ios.")
        #expect(names.correct("open key row dot swift", mention: nil) == "open KeyRow.swift")
    }

    @Test func soundAlikesBecomeTheName() {
        #expect(names.correct("attach tee mux", mention: nil) == "attach tmux")
        #expect(names.correct("open nom shub", mention: nil) == "open nam-shub")
    }

    @Test func aLongerNameWinsOverAShorterOne() {
        let both = matcher([.init(text: "KeyRow", source: .window), .init(text: "KeyRow.swift", source: .file)])
        #expect(both.correct("open key row dot swift", mention: nil) == "open KeyRow.swift")
        #expect(both.correct("open key row", mention: nil) == "open KeyRow")
    }

    @Test func atAFileBecomesAMention() {
        // "at auth dot ts" sounds like auth.ts too; "at" must stay for the mention.
        let files = matcher([.init(text: "auth.ts", source: .file, path: "src/auth.ts")])
        #expect(files.correct("look at auth dot ts", mention: "@") == "look @src/auth.ts")
        #expect(files.correct("look at auth dot ts", mention: nil) == "look at auth.ts")
    }

    @Test func aSpanStopsAtACommaAndACommonWordStays() {
        #expect(names.correct("et, ios", mention: nil) == "et, ios")
        #expect(names.correct("the", mention: nil) == "the")
    }
}
