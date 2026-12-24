/// A session's connect attempts (Board #171). A new attempt, or a
/// disconnect, makes the attempt before it old. An attempt checks after each
/// await: an old one closes what it connected and stops, and its errors are
/// ignored. Else a connect that ends after the owner left connects the
/// closed session again (it mutes pushes), and an old attempt that fails
/// schedules a reconnect over the new connection.
public struct ConnectRuns: Sendable {
    public typealias ID = Int

    private var last: ID = 0
    /// The attempt that may connect; nil after a disconnect.
    public private(set) var current: ID?

    public init() {}

    /// A new attempt: every older one is old from now on.
    public mutating func start() -> ID {
        last += 1
        current = last
        return last
    }

    /// A disconnect: no attempt is current.
    public mutating func stop() {
        current = nil
    }

    public func isCurrent(_ id: ID) -> Bool {
        id == current
    }
}
