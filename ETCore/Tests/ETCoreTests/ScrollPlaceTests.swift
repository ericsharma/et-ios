import Testing
@testable import ETCore

/// A live transcript, 600 points high on the screen (Board #191).
struct ScrollPlaceTests {
    @Test func newLinesKeepTheReaderAtTheEnd() {
        let end = ScrollPlace(top: 400, bottom: 1000, height: 1000)
        #expect(end.isEnd)
        // A long line came: the end moved, the reader did not.
        let grown = ScrollPlace(top: 400, bottom: 1000, height: 1600)
        #expect(!grown.isEnd)
        #expect(grown.follows(true, from: end))
    }

    @Test func theReaderGoesUpAndStaysThere() {
        let end = ScrollPlace(top: 400, bottom: 1000, height: 1000)
        let up = ScrollPlace(top: 100, bottom: 700, height: 1000)
        #expect(!up.follows(true, from: end))
        // New lines while the reader reads above: no pull back to the end.
        let grown = ScrollPlace(top: 100, bottom: 700, height: 1600)
        #expect(!grown.follows(false, from: up))
        // Back down by hand, near enough to the end.
        let back = ScrollPlace(top: 950, bottom: 1550, height: 1600)
        #expect(back.isEnd)
        #expect(back.follows(false, from: grown))
    }

    @Test func aShortPageIsAtItsEnd() {
        #expect(ScrollPlace(top: 0, bottom: 600, height: 300).isEnd)
    }
}
