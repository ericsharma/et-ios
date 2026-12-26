/// A message field, and the message it sends to a session (Board #343). The
/// text stays in the field until the terminal took it. One that did not get
/// there stays here too, when the field has other words by then.
public struct MessageField: Equatable, Sendable {
    /// A message that did not get to its session, or perhaps did.
    public struct Unsent: Equatable, Sendable {
        public let text: String
        /// Its write broke off: the session can have it already.
        public let unsure: Bool

        public init(text: String, unsure: Bool) {
            self.text = text
            self.unsure = unsure
        }
    }

    public var text: String
    /// On its way now.
    public private(set) var sending: String?
    /// The last message, if it did not get there.
    public private(set) var unsent: Unsent?
    /// The one on its way was sent before, and perhaps got there.
    private var doubt = false

    public init(_ text: String = "") { self.text = text }

    /// The field's text, for a send that starts now. nil: the field is
    /// empty, or a message is on its way (a second tap).
    public mutating func begin() -> String? { begin(text) }

    /// The message that did not get there, for another try.
    public mutating func beginAgain() -> Unsent? {
        guard let message = unsent, begin(message.text) != nil else { return nil }
        return message
    }

    private mutating func begin(_ message: String) -> String? {
        guard sending == nil, !message.isEmpty else { return nil }
        sending = message
        doubt = unsent == Unsent(text: message, unsure: true)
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
            keep(Unsent(text: message, unsure: doubt || result == .unsure))
        }
        doubt = false
    }

    /// A message from another field, which is gone.
    public mutating func keep(_ message: Unsent) {
        unsent = message
        if text.isEmpty { text = message.text }
    }

    /// The owner needs it no more.
    public mutating func forget() { unsent = nil }
}
