/// Answers from the Lock Screen that run now (Board #182): Yes or Reply on an
/// agent's push, Accept / Revise / Confirm / Deny on a Board push. They share
/// the session's one connection, and with the app closed only the last one
/// to end closes it. Else the first one closed it under the second, which
/// waited out its 20 s or lost its call and sent a failure notification.
public struct PushAnswers: Sendable {
    public private(set) var running = 0

    public init() {}

    public mutating func begin() {
        running += 1
    }

    /// True when it was the last one: the connection can go.
    public mutating func end() -> Bool {
        running = max(running - 1, 0)
        return running == 0
    }
}
