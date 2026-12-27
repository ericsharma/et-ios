/// A message field, and the message it sends to a session (Board #343). The
/// text stays in the field until the terminal took it. One that did not get
/// there stays here too, when the field has other words by then.
public struct MessageField: Equatable, Sendable {
    /// A message that did not get to its session, or perhaps did.
    public struct Unsent: Equatable, Sendable {
        public let text: String
        /// Its write broke off: the session can have it already.
        public let unsure: Bool
        /// It went to etd as a command (plans/011), not to the terminal: it
        /// is never typed there, and only the owner sends it once more.
        public let structured: Bool

        public init(text: String, unsure: Bool, structured: Bool = false) {
            self.text = text
            self.unsure = unsure
            self.structured = structured
        }
    }

    /// Where a message goes: a conversation (a transcript), after its last
    /// turn when it was written. Pi's `/tree`, `/new` or Claude's `/clear`
    /// in the terminal moves the session to another one (et-ios 010).
    public struct Target: Equatable, Sendable {
        public let conversation: String
        public let turn: String?

        public init(conversation: String, turn: String?) {
            self.conversation = conversation
            self.turn = turn
        }
    }

    public var text: String
    /// What the text was written for.
    public private(set) var target: Target?
    /// The session moved to another conversation or branch since the text
    /// was written: it is not sent there without the owner's word.
    public private(set) var moved = false
    /// On its way now.
    public private(set) var sending: String?
    /// The last message, if it did not get there.
    public private(set) var unsent: Unsent?
    /// The one on its way was sent before, and perhaps got there.
    private var doubt = false
    /// The one on its way goes to etd as a command.
    private var structured = false

    public init(_ text: String = "") { self.text = text }

    /// The field's text, for a send that starts now. nil: the field is
    /// empty, or a message is on its way (a second tap).
    /// `structured`: it goes to etd as a command, not to the terminal.
    public mutating func begin(structured: Bool = false) -> String? { begin(text, structured: structured) }

    /// The message that did not get there, for another try.
    public mutating func beginAgain() -> Unsent? {
        guard let message = unsent, begin(message.text, structured: message.structured) != nil else { return nil }
        return message
    }

    private mutating func begin(_ message: String, structured: Bool) -> String? {
        guard sending == nil, !message.isEmpty else { return nil }
        sending = message
        doubt = unsent.map { $0.text == message && $0.unsure } ?? false
        self.structured = structured
        unsent = nil
        return message
    }

    /// What the owner wrote meanwhile stays, whatever the result.
    public mutating func end(_ result: SendResult) {
        guard let message = sending else { return }
        sending = nil
        if result == .sent {
            text = ReplyDraft.after(sending: message, ok: true, now: text)
        } else {
            keep(Unsent(text: message, unsure: doubt || result == .unsure, structured: structured))
        }
        (doubt, structured) = (false, false)
    }

    /// A message from another field, which is gone.
    public mutating func keep(_ message: Unsent) {
        unsent = message
        if text.isEmpty { text = message.text }
    }

    /// The owner needs it no more.
    public mutating func forget() { unsent = nil }

    /// The page shows `conversation` with these turns (all of it, on the
    /// branch the agent is at). Words written for another conversation, or
    /// after a turn that is not in this one any more, are `moved`; an empty
    /// field just goes along.
    public mutating func aim(conversation: String, turns: [String]) {
        let now = Target(conversation: conversation, turn: turns.last)
        guard let target, hasWords else {
            (target, moved) = (now, false)
            return
        }
        if target.conversation != conversation || target.turn.map({ !turns.contains($0) }) == true { moved = true }
    }

    /// The owner looked at it: it goes where the session is now.
    public mutating func confirmMove() {
        (target, moved) = (nil, false)
    }

    private var hasWords: Bool { !text.isEmpty || unsent != nil || sending != nil }
}
