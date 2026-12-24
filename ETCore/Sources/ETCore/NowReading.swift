/// What read-aloud reads now (Board #181): the phone voice's utterance or
/// the server voice's player, by its ObjectIdentifier. A stopped utterance
/// tells its end later (didCancel, or didFinish on the Mac), after the next
/// reading may have started; only the end of the current reading ends
/// read-aloud. Else that late end cleared the natural voice's player and
/// closed the audio session as it began. A stopped utterance stays current
/// until its end comes or another reading starts: the session closes only
/// once the voice is silent.
public struct NowReading: Sendable {
    public private(set) var current: ObjectIdentifier?

    public init() {}

    /// A new reading: the end of an older one changes nothing from now on.
    public mutating func start(_ reading: ObjectIdentifier) {
        current = reading
    }

    /// Read-aloud is over.
    public mutating func stop() {
        current = nil
    }

    public func isCurrent(_ reading: ObjectIdentifier) -> Bool {
        reading == current
    }
}
