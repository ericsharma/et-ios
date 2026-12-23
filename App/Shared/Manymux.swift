/// One machine on the Machines screen: its manymux sessions, or why they
/// couldn't be listed.
struct MmMachine: Identifiable, Equatable, Sendable {
    var name: String
    var sessions: [MmSessionInfo]
    var error: String?
    /// Its own connection is being made: the row says "Connecting…", not an error.
    var connecting = false
    var id: String { name }
}
