/// How far back a transcript was read (Board #344). The archive goes on from
/// the byte asked for to the next whole line. When that byte is inside a long
/// line, the lines begin where they did before. So a step back goes from the
/// byte, not from the lines: always farther, until the start.
public struct TranscriptReach: Equatable, Sendable {
    /// The bytes read first, and for each step back.
    private let tail: UInt64
    /// The earliest byte asked for.
    private var asked: UInt64 = 0
    /// The last step back. It doubles while the steps end in one long line.
    private var step: UInt64
    /// Where the lines begin now, and before the last step back.
    private var start: UInt64?
    private var before: UInt64?

    public init(tail: UInt64) {
        self.tail = tail
        step = tail
    }

    /// The byte to begin at in a transcript of `size` bytes.
    public mutating func first(size: UInt64) -> UInt64 {
        self = TranscriptReach(tail: tail)
        asked = size > tail ? size - tail : 0
        return asked
    }

    /// The next byte to ask for. nil: all of it is here.
    public mutating func earlier() -> UInt64? {
        guard asked > 0 else { return nil }
        step = broughtLines ? tail : step.multipliedReportingOverflow(by: 2).overflow ? .max : step * 2
        before = start ?? before
        start = nil
        asked = asked > step ? asked - step : 0
        return asked
    }

    /// The first lines came, and `end` is the byte after them. Returns the
    /// byte where they begin; 0 when nothing can be read before them.
    public mutating func began(_ lines: [String], end: UInt64) -> UInt64 {
        let from = Transcript.start(of: lines, end: end)
        // The archive's file is shorter than it was.
        if end < asked { asked = from }
        let start = asked == 0 ? 0 : max(from, asked)
        self.start = start
        return start
    }

    /// The last read had lines from before the ones that were here.
    public var broughtLines: Bool {
        guard let start else { return false }
        return before.map { start < $0 } ?? true
    }
}
