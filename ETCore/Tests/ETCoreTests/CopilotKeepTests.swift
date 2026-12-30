import Foundation
import Testing
@testable import ETCore

/// The Copilot's instruction and draft per session, across a disconnect and
/// a relaunch (plans/007, plans/002).
@Suite struct CopilotKeepTests {
    @Test func perSession() {
        var keep = CopilotKeep()
        keep.setInstruction("shorter", of: "trigkey/claude")
        keep.setDraft("Run the tests, then push.", of: "trigkey/claude")
        keep.setInstruction("why red?", of: "gmktec/pi")
        #expect(keep.words(of: "trigkey/claude") == .init(instruction: "shorter", draft: "Run the tests, then push."))
        #expect(keep.words(of: "gmktec/pi") == .init(instruction: "why red?"))
        #expect(keep.words(of: "mac-mini/zsh") == .init())
    }

    @Test func survivesARelaunch() throws {
        var keep = CopilotKeep()
        keep.setDraft("Fix the login bug", of: "trigkey/claude")
        let again = try JSONDecoder().decode(CopilotKeep.self, from: JSONEncoder().encode(keep))
        #expect(again == keep)
        #expect(again.words(of: "trigkey/claude").draft == "Fix the login bug")
    }

    @Test func aDraftGoesOnlyWhenTheSessionTookItUnchanged() {
        var keep = CopilotKeep()
        keep.setDraft("Run the tests", of: "s")
        // The connection dropped: the draft stays.
        keep.sent("Run the tests", ok: false, of: "s")
        #expect(keep.words(of: "s").draft == "Run the tests")
        // Edited while it was sent: the new words stay.
        keep.setDraft("Run the tests, then push", of: "s")
        keep.sent("Run the tests", ok: true, of: "s")
        #expect(keep.words(of: "s").draft == "Run the tests, then push")
        keep.sent("Run the tests, then push", ok: true, of: "s")
        #expect(keep.words(of: "s").draft == nil)
    }

    @Test func blankIsNoDraft() {
        var keep = CopilotKeep()
        keep.setDraft("  \n", of: "s")
        #expect(keep.words(of: "s").draft == nil)
        keep.setDraft("x", of: "s")
        keep.setDraft(nil, of: "s")
        #expect(keep == CopilotKeep())
    }

    @Test func theOldestGoFirst() {
        var keep = CopilotKeep()
        for i in 0...CopilotKeep.limit { keep.setInstruction("i\(i)", of: "m/s\(i)") }
        #expect(keep.words(of: "m/s0") == .init())
        #expect(keep.words(of: "m/s1").instruction == "i1")
        // A change makes it the newest.
        keep.setInstruction("again", of: "m/s1")
        keep.setInstruction("new", of: "m/new")
        #expect(keep.words(of: "m/s1").instruction == "again")
        #expect(keep.words(of: "m/s2") == .init())
    }
}
