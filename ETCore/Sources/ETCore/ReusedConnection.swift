/// The share sheet's connection to the picked machine (Board #194). A send
/// reuses the connection that listed the machine's sessions. A failed send
/// forgets it: the connection may be closed, and Try Again on a closed one
/// fails at once, each time, until the sheet is closed.
public struct ReusedConnection<Host: AnyObject & Sendable>: Sendable {
    public private(set) var host: Host?
    /// The machine `host` is connected to.
    public private(set) var machine: String?

    public init() {}

    /// The connection to `machine`, if there is one to reuse.
    public func reuse(for machine: String) -> Host? {
        self.machine == machine ? host : nil
    }

    public mutating func keep(_ host: Host, for machine: String) {
        self.host = host
        self.machine = machine
    }

    /// A send on `host` failed: the next send connects again.
    public mutating func failed(_ host: Host) {
        guard self.host === host else { return }
        self.host = nil
        machine = nil
    }
}
