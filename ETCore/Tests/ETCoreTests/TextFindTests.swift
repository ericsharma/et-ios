import Foundation
import Testing
@testable import ETCore

/// Find in a page, a conversation or a frozen screen (plans/008).
struct TextFindTests {
    @Test func caseAndAccentsDoNotCount() {
        let ranges = TextFind.ranges(of: "cafe", in: "Café, CAFE and cafeteria")
        #expect(ranges.map(\.location) == [0, 6, 15])
        #expect(ranges.allSatisfy { $0.length == 4 })
    }

    @Test func wholeWordsSkipPartsOfWords() {
        let text = "concat cat cat_x cats (cat)"
        #expect(TextFind.ranges(of: "cat", in: text).count == 5)
        #expect(TextFind.ranges(of: "cat", in: text, wholeWords: true).map(\.location) == [7, 23])
    }

    @Test func matchesDoNotOverlap() {
        #expect(TextFind.ranges(of: "aa", in: "aaaaa").map(\.location) == [0, 2])
    }

    @Test func nothingToFind() {
        #expect(TextFind.ranges(of: "", in: "text").isEmpty)
        #expect(TextFind.ranges(of: "x", in: "").isEmpty)
        let find = TextFind("", in: ["text"])
        #expect(find.current == nil)
        #expect(find.position == "")
        #expect(TextFind("zebra", in: ["text"]).position == "No matches")
    }

    @Test func rangesCountUTF16() {
        // 👋 is two UTF-16 units, as UITextView counts.
        let ranges = TextFind.ranges(of: "hi", in: "👋 hi")
        #expect(ranges == [NSRange(location: 3, length: 2)])
    }

    @Test func matchesAcrossTextsInOrder() {
        let find = TextFind("run", in: ["Run the tests", "nothing here", "run, then run again"])
        #expect(find.matches.map(\.text) == [0, 2, 2])
        #expect(find.texts == [0, 2])
        #expect(find.currentMatch == TextFind.Match(text: 0, location: 0, length: 3))
        #expect(find.position == "1 of 3")
    }

    @Test func nextAndPreviousWrapAround() {
        var find = TextFind("a", in: ["a", "a", "a"])
        find.next()
        find.next()
        #expect(find.current == 2)
        find.next()
        #expect(find.current == 0)
        find.previous()
        #expect(find.current == 2)
        #expect(find.position == "3 of 3")
    }

    @Test func aTerminalStartsAtTheNewest() {
        let find = TextFind("error", in: ["error: one", "ok", "error: two"], start: .last)
        #expect(find.currentMatch?.text == 2)
    }

    @Test func selectFromWhereTheReaderIs() {
        var find = TextFind("x", in: ["x", "", "", "x", "x"])
        find.select(from: 2)
        #expect(find.currentMatch?.text == 3)
        find.select(from: 9)
        #expect(find.current == 0)
    }

    @Test func noMatchMovesNowhere() {
        var find = TextFind("q", in: ["abc"])
        find.next()
        find.previous()
        find.select(from: 0)
        #expect(find.current == nil)
        #expect(find.currentMatch == nil)
    }

    @Test func manyMatchesAreCapped() {
        let find = TextFind("e", in: [String(repeating: "e", count: TextFind.limit + 10)])
        #expect(find.matches.count == TextFind.limit)
        #expect(find.capped)
        #expect(find.position == "1 of \(TextFind.limit)+")
    }

    @Test func snippetIsTheMatchLine() {
        let text = "first line\n  the build failed here\nlast line"
        let find = TextFind("failed", in: [text])
        #expect(TextFind.snippet(find.currentMatch!, in: text) == "the build failed here")
    }

    @Test func longLinesAreCutAroundTheMatch() {
        let text = String(repeating: "a", count: 100) + " needle " + String(repeating: "b", count: 100)
        let match = TextFind("needle", in: [text]).currentMatch!
        let snippet = TextFind.snippet(match, in: text, width: 30)
        #expect(snippet.hasPrefix("…"))
        #expect(snippet.hasSuffix("…"))
        #expect(snippet.contains("needle"))
        #expect(snippet.count <= 32)
    }

    @Test func aShortLineIsWhole() {
        let text = "needle at the start"
        let match = TextFind("needle", in: [text]).currentMatch!
        #expect(TextFind.snippet(match, in: text, width: 30) == text)
    }
}
