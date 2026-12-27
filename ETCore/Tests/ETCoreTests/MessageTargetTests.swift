import Testing
@testable import ETCore

/// A message written under a page goes to the conversation, and the branch
/// of it, that it was written for, or the owner says so (et-ios 010).
struct MessageTargetTests {
    @Test func anEmptyFieldGoesAlong() {
        var field = MessageField()
        field.aim(conversation: "m/a", turns: ["t1"])
        field.aim(conversation: "m/b", turns: ["u1"])
        #expect(!field.moved)
        #expect(field.target == .init(conversation: "m/b", turn: "u1"))
    }

    /// The agent goes on, or the owner types in the terminal: the turn the
    /// words came after is still there.
    @Test func newTurnsAreTheSameConversation() {
        var field = MessageField()
        field.aim(conversation: "m/a", turns: ["t1", "t2"])
        field.text = "and the tests?"
        field.aim(conversation: "m/a", turns: ["t1", "t2", "t3"])
        #expect(!field.moved)
        #expect(field.target?.turn == "t2")
    }

    /// Kept over a lost connection: the same turns again.
    @Test func aReconnectKeepsTheDraft() {
        var field = MessageField()
        field.aim(conversation: "m/a", turns: ["t1"])
        field.text = "draft"
        field.aim(conversation: "m/a", turns: ["t1"])
        #expect(!field.moved && field.text == "draft")
    }

    /// Pi's /tree to an earlier entry: the turn is on a sibling now.
    @Test func anotherBranchMovesIt() {
        var field = MessageField()
        field.aim(conversation: "m/pi", turns: ["u1", "u2", "u3"])
        field.text = "push it"
        field.aim(conversation: "m/pi", turns: ["u1", "u5"])
        #expect(field.moved)
        #expect(field.text == "push it")
        // Moving back does not take the owner's word away.
        field.aim(conversation: "m/pi", turns: ["u1", "u2", "u3"])
        #expect(field.moved)
        field.confirmMove()
        #expect(!field.moved)
        field.aim(conversation: "m/pi", turns: ["u1", "u5"])
        #expect(!field.moved && field.target?.turn == "u5")
    }

    /// /clear, /new or a resumed session: another transcript, also on
    /// another machine with the same session name.
    @Test func anotherConversationMovesIt() {
        var field = MessageField()
        field.aim(conversation: "mac/main", turns: ["t1"])
        field.text = "yes"
        field.aim(conversation: "pc/main", turns: ["t1"])
        #expect(field.moved)
    }

    /// A message that did not get there counts as words.
    @Test func anUnsentMessageMovesToo() {
        var field = MessageField()
        field.aim(conversation: "m/a", turns: ["t1"])
        field.text = "go"
        _ = field.begin()
        field.end(.notSent)
        field.text = ""
        field.aim(conversation: "m/b", turns: [])
        #expect(field.moved && field.unsent?.text == "go")
    }
}
