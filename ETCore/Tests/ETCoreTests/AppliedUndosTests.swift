import Foundation
import Testing
@testable import ETCore

/// Undo across meta runs (plans/009 step 4).
@Suite struct AppliedUndosTests {
    static func undo(_ run: String, _ proposal: String = "p1", machine: String = "trigkey", base: String = "new") -> AppliedUndo {
        AppliedUndo(runId: run, finding: "f1", proposal: proposal, title: "Fewer denials", machine: machine,
                    path: "~/.claude/CLAUDE.md", base: base, content: "old", appliedAt: Date(timeIntervalSince1970: 1_798_000_000))
    }

    @Test func aNewerRunLeavesTheEarlierChangesToUndo() {
        var undos = AppliedUndos()
        undos.keep(Self.undo("r1"))
        undos.keep(Self.undo("r1", "p2"))
        undos.keep(Self.undo("r2", "p3"))
        // r2 is the run on the screen: r1's changes are the earlier ones, newest first.
        #expect(undos.earlier(than: "r2", current: []).map(\.proposal) == ["p2", "p1"])
        // No run loaded: all of them.
        #expect(undos.earlier(than: nil, current: []).count == 3)
    }

    @Test func aChangeTheCurrentRunUndoesIsNotTwice() {
        var undos = AppliedUndos()
        undos.keep(Self.undo("r1"))
        undos.keep(Self.undo("r1", "p2"))
        #expect(undos.earlier(than: "r2", current: [Self.undo("r2").change]).map(\.proposal) == ["p2"])
    }

    @Test func theSameChangeOnceWithItsNewestBase() {
        var undos = AppliedUndos()
        undos.keep(Self.undo("r1", base: "new"))
        undos.keep(Self.undo("r2", base: "newer"))
        #expect(undos.items.count == 1)
        #expect(undos.items.first?.runId == "r2")
        #expect(undos.items.first?.base == "newer")
        // Other machines are other changes.
        undos.keep(Self.undo("r2", machine: "gmktec"))
        #expect(undos.items.count == 2)
    }

    @Test func undoneGoes() {
        var undos = AppliedUndos()
        undos.keep(Self.undo("r1"))
        undos.remove(Self.undo("r1").id)
        #expect(undos.items.isEmpty)
    }

    @Test func fiftyAtMostTheOldestGoFirst() throws {
        var undos = AppliedUndos()
        for i in 0..<(AppliedUndos.limit + 5) { undos.keep(Self.undo("r\(i)", "p\(i)")) }
        #expect(undos.items.count == AppliedUndos.limit)
        #expect(undos.items.first?.proposal == "p5")
        let again = try JSONDecoder().decode(AppliedUndos.self, from: JSONEncoder().encode(undos))
        #expect(again == undos)
    }
}
