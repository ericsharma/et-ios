/// What came of the owner's answer to an agent's question
/// (docs/PLAN-focus.md §3.4).
public enum AnswerResult: Equatable, Sendable {
    case sent
    /// The agent is not at that question any more: nothing was typed.
    case movedOn
    case failed(String)

    /// The question is over, typed or not: the reply sheet closes. After a
    /// failure it stays open with the text, to send again.
    public var settled: Bool {
        if case .failed = self { return false }
        return true
    }
}

/// The message written under a session's page.
public enum MessageDraft {
    /// Dictated, pasted or kept text goes after what is there.
    public static func adding(_ text: String, to draft: String) -> String {
        draft.isEmpty || draft.last?.isWhitespace == true ? draft + text : draft + " " + text
    }
}
