import Foundation
import Testing
@testable import ETCore

@Suite struct LogTailTests {
    @Test func aShortLogStays() {
        let data = Data("a\nb\n".utf8)
        #expect(LogTail.keep(data, max: 10) == data)
    }

    @Test func aLongLogKeepsWholeLinesFromTheEnd() {
        let data = Data("first line\nsecond\nthird\n".utf8)
        #expect(String(decoding: LogTail.keep(data, max: 12), as: UTF8.self) == "third\n")
        #expect(String(decoding: LogTail.keep(data, max: 13), as: UTF8.self) == "second\nthird\n")
        #expect(LogTail.keep(Data("no newline at all".utf8), max: 5).isEmpty)
    }

    @Test func theLastLines() {
        let data = Data("1\n2\n3\n".utf8)
        #expect(LogTail.lines(data, count: 2) == ["2", "3"])
        #expect(LogTail.lines(data, count: 9) == ["1", "2", "3"])
        #expect(LogTail.lines(Data(), count: 3).isEmpty)
    }
}
