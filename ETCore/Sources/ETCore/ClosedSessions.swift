import Foundation

/// Home's Restore row, on the iPhone and the Mac: the sessions the hub's
/// checkpoint has that are not running, less the ones the owner closed.
public struct ClosedSessionsState: Sendable {
    public struct Missing: Sendable, Equatable {
        public var checkpoint: MmCheckpoint
        public var sessions: [MmCheckpoint.Saved]
    }

    /// What the row offers; nil when nothing is missing.
    public private(set) var missing: Missing?
    /// Closed on purpose (ended here, or hidden from the row): not offered
    /// again while the checkpoint still lists them.
    private var closed: Set<String> = []
    /// The last `mm checkpoint show` could not be read (logged once).
    private var unread = false

    public init() {}

    /// The hub's `mm checkpoint show` against the running sessions. `running`
    /// and the targets: a bare name on `hub`, "machine/name" elsewhere.
    /// `unanswered`: machines that list no sessions now, though theirs may
    /// run. Returns true the first time the output can't be read.
    @discardableResult
    public mutating func read(show output: String, hub: String, running: Set<String>, unanswered: Set<String>) -> Bool {
        guard let checkpoint = MmCheckpoint(show: output) else {
            let first = !output.hasPrefix("nothing") && !unread
            unread = !output.hasPrefix("nothing")
            missing = nil
            return first
        }
        unread = false
        closed.formIntersection(checkpoint.targets)
        let sessions = checkpoint.missing(running: running).filter { saved in
            let machine = saved.target.contains("/") ? String(saved.target.prefix { $0 != "/" }) : hub
            return !closed.contains(saved.target) && !unanswered.contains(machine)
        }
        missing = sessions.isEmpty ? nil : Missing(checkpoint: checkpoint, sessions: sessions)
        return false
    }

    /// The row's Hide: these stay closed.
    public mutating func hide() {
        closed.formUnion(missing?.sessions.map(\.target) ?? [])
        missing = nil
    }

    /// The owner ended it here: no Restore offers it.
    public mutating func ended(_ name: String, on machine: String, hub: String) {
        closed.insert(machine == hub ? name : machine + "/" + name)
    }

    /// The running sessions of `machines` (name, its sessions' names), as
    /// the checkpoint spells them.
    public static func running(_ machines: [(name: String, sessions: [String])], hub: String) -> Set<String> {
        Set(machines.flatMap { machine in machine.sessions.map { machine.name == hub ? $0 : machine.name + "/" + $0 } })
    }

    /// What `mm checkpoint restore` printed, for the alert.
    public static func restoreText(_ output: String, exitCode: Int) -> String {
        let text = MmCheckpoint.stripANSI(output).trimmingCharacters(in: .whitespacesAndNewlines)
        return (text.isEmpty ? "No output" : text) + (exitCode == 0 ? "" : "\n\n(exit \(exitCode))")
    }
}
