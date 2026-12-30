import Testing
@testable import ETCore

@Suite struct TokenTextTests {
    @Test func countsInShortWords() {
        #expect(TokenText.count(0) == "0")
        #expect(TokenText.count(980) == "980")
        #expect(TokenText.count(52_000) == "52k")
        #expect(TokenText.count(1_500) == "1.5k")
        #expect(TokenText.count(999_499) == "999k")
        #expect(TokenText.count(999_500) == "1M")
        #expect(TokenText.count(4_100_000) == "4.1M")
        #expect(TokenText.count(12_345_678) == "12M")
        #expect(TokenText.count(1_200_000_000) == "1.2B")
    }

    @Test func aTasksLine() {
        #expect(TokenText.task(input: 4_100_000, cached: 3_900_000, output: 52_000) == "This task: 4.1M in, 3.9M of it cached · 52k out")
        #expect(TokenText.line(input: 900, cached: 0, output: 12) == "900 in · 12 out")
    }

    @Test func windowsFromNow() {
        #expect(TokenText.Window.allCases.map(\.label) == ["24 h", "7 days", "30 days", "90 days"])
        #expect(TokenText.Window.week.since(now: 1_000_000) == 1_000_000 - 604_800)
        #expect(TokenText.Window.quarter.since(now: 100) == 0)
    }

    @Test func barsAndNotes() {
        #expect(TokenText.share(50, of: 200) == 0.25)
        #expect(TokenText.share(5, of: 0) == 0)
        let notes = TokenText.notes(unreported: [("grok", 1), ("antigravity", 3)], keepDays: 90)
        #expect(notes == [
            "Grok Build: not reported (1 session): it writes no tokens.",
            "Antigravity CLI: not reported (3 sessions): it writes no tokens.",
            "Without sessions on Do not record, and without subagents' own files: the archive does not have them.",
            "The archive keeps 90 days: an older session is not in the sum.",
        ])
        #expect(TokenText.notes(unreported: [], keepDays: 0).count == 1)
        #expect(TokenText.error("Error: does not know this request") == "Tokens need etd 0.0.53 or newer on the Logbook's archive")
    }
}
