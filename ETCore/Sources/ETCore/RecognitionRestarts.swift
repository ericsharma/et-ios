import Foundation

/// Dictation's restarts (Board #196). A recognition that ends while the
/// owner still dictates starts the next one at once. One that ends right
/// after its start with no words, a few times in a row, is a recognizer that
/// can't work (a broken speech model): dictation stops and says so, instead
/// of restarting without end under "Listening…".
public struct RecognitionRestarts: Sendable {
    /// Quick empty ends in a row after which dictation stops.
    public static let limit = 3
    /// An end this soon after the start counts as quick.
    public static let quick: TimeInterval = 2

    private var startedAt: Date?
    private var heardWords = false
    public private(set) var quickEmptyEnds = 0

    public init() {}

    /// A recognition starts.
    public mutating func start(at now: Date) {
        startedAt = now
        heardWords = false
    }

    /// The recognition has words.
    public mutating func heard() {
        heardWords = true
    }

    /// The recognition ended. False: stop, the recognizer doesn't work.
    public mutating func ended(at now: Date) -> Bool {
        if !heardWords, let startedAt, now.timeIntervalSince(startedAt) < Self.quick {
            quickEmptyEnds += 1
        } else {
            quickEmptyEnds = 0
        }
        return quickEmptyEnds < Self.limit
    }
}
