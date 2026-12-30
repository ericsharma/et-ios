import Testing
@testable import ETCore

@Suite struct SessionChangesTests {
    @Test func onlyARecordedSessionWithAFolderIsAsked() {
        #expect(SessionChanges.asks(folder: "/home/eric/app", paused: false))
        #expect(!SessionChanges.asks(folder: "/home/eric/app", paused: true), "Do not record")
        #expect(!SessionChanges.asks(folder: "", paused: false))
        #expect(!SessionChanges.asks(folder: nil, paused: false), "no transcript yet")
    }

    @Test func theButtonCountsWhatIsNotCommittedFirst() {
        #expect(SessionChanges.count(why: "", uncommitted: 2, sinceBegan: 5) == 2)
        #expect(SessionChanges.count(why: "", uncommitted: 0, sinceBegan: 5) == 5, "all committed")
        #expect(SessionChanges.count(why: "", uncommitted: 0, sinceBegan: 0) == nil, "a clean folder: no button")
        #expect(SessionChanges.count(why: "not in a git repository", uncommitted: 0, sinceBegan: 0) == nil)
        #expect(SessionChanges.count(why: "Do not record: …", uncommitted: 3, sinceBegan: 3) == nil)
    }

    @Test func aPageOpensOnWhatIsNotCommitted() {
        #expect(SessionChanges.first(uncommitted: 2, sinceBegan: 5) == .uncommitted)
        #expect(SessionChanges.first(uncommitted: 0, sinceBegan: 5) == .sinceStart)
        #expect(SessionChanges.first(uncommitted: 0, sinceBegan: 0) == .uncommitted)
    }

    @Test func otherSessionsInTheCheckoutAreNamed() {
        #expect(SessionChanges.othersNote([]) == nil)
        #expect(SessionChanges.othersNote(["shell"]) == "shell also works in this checkout: their edits are in this diff too.")
        #expect(SessionChanges.othersNote(["a", "b", "c"]) == "a, b and c also work in this checkout: their edits are in this diff too.")
    }
}
