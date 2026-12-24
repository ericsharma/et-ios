import Testing
@testable import ETCore

/// The orders from Board #175, as a task page's Send, Revise, Done and Drop
/// meet them.
@Suite struct ReplyDraftTests {
    @Test func failedSendKeepsTheText() {
        // A long Revise note; the connection has just dropped.
        let note = "Revise: keep the old name.\nAnd add a test for the empty case."
        #expect(ReplyDraft.after(sending: note, ok: false, now: note) == note)
    }

    @Test func sentTextIsCleared() {
        let note = "Looks good  \n"
        #expect(ReplyDraft.outgoing(note) == "Looks good")
        #expect(ReplyDraft.after(sending: note, ok: true, now: note) == "")
    }

    @Test func textTypedDuringTheSendStays() {
        // The owner typed on while the request ran: their text is not the
        // one that was sent, so it is not cleared.
        let sent = "First part."
        let typed = "First part. And a second thought."
        #expect(ReplyDraft.after(sending: sent, ok: true, now: typed) == typed)
        #expect(ReplyDraft.after(sending: sent, ok: false, now: typed) == typed)
    }

    @Test func emptyNoteForDoneOrDrop() {
        // Done and Drop send an empty field as no note.
        #expect(ReplyDraft.outgoing(" \n") == "")
        #expect(ReplyDraft.after(sending: "", ok: true, now: "") == "")
    }
}
