import Foundation

/// A machine of the network that may stand in for the saved hub while it
/// sleeps (plans/005 step 5): the app keeps the last network's machines next
/// to the server (`HubPeerStore`), so it knows them before it connects.
public struct HubPeer: Codable, Sendable, Hashable {
    public var endpointId: String
    public var name: String
    /// The machine's own relays; empty on n0's.
    public var relays: [String]
    /// nil when not known (a record of another E.T.): never a stand-in.
    public var isMachine: Bool?
    /// Someone's the owner helps (`etd manage`). nil when not known: never
    /// a stand-in (docs/SECURITY.md).
    public var managed: Bool?

    public init(endpointId: String, name: String, relays: [String], isMachine: Bool?, managed: Bool?) {
        self.endpointId = endpointId
        self.name = name
        self.relays = relays
        self.isMachine = isMachine
        self.managed = managed
    }

    /// An owner's machine, known to be one: only these stand in.
    public var mayStandIn: Bool { isMachine == true && managed == false }
}

/// Which machine the app connects to: the saved hub, and while it does not
/// answer, the network's other machines (plans/005 step 5). A peer is only
/// ever the connection of this run; the saved hub stays the server's.
public enum HubFailover {
    /// One machine to try.
    public struct Candidate: Sendable, Hashable {
        public var endpointId: String
        public var relayURL: String?
        /// The peer's network name; nil for the saved hub.
        public var name: String?

        public init(endpointId: String, relayURL: String?, name: String?) {
            self.endpointId = endpointId
            self.relayURL = relayURL
            self.name = name
        }

        public var isPeer: Bool { name != nil }
    }

    /// How long the hub (and then each peer) has alone before the next one
    /// is tried too.
    public static let probe: Duration = .seconds(4)

    /// The saved hub first, then the peers that may stand in, by name, each
    /// machine once. None without a saved hub.
    public static func candidates(primary: ServerConfig, peers: [HubPeer]) -> [Candidate] {
        guard let hub = primary.irohEndpointId else { return [] }
        var seen: Set<String> = [hub]
        let others = peers
            .filter(\.mayStandIn)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .filter { seen.insert($0.endpointId).inserted }
            .map { Candidate(endpointId: $0.endpointId, relayURL: $0.relays.first, name: $0.name) }
        return [Candidate(endpointId: hub, relayURL: primary.irohRelayURL, name: nil)] + others
    }

    /// The line while a peer stands in.
    public static func banner(peer: String, hub: String) -> String {
        "via \(peer) (\(hub) is asleep)"
    }

    private enum Event<Host: Sendable>: Sendable {
        case connected(Int, Host)
        case failed(Int, any Error)
        case waited(Int)
    }

    /// Connects to the first candidate that answers. Each one has `probe`
    /// alone before the next starts too, or less when it fails sooner; one
    /// that started keeps trying, so the hub still wins when it answers
    /// first. A connection that comes after the winner is `discard`ed (a
    /// connect does not stop when its task is cancelled). When all fail, the
    /// first one's error: the saved hub's.
    public static func first<Host: Sendable>(
        of candidates: [Candidate], probe: Duration = probe,
        connect: @escaping @Sendable (Candidate) async throws -> Host,
        discard: @escaping @Sendable (Host) async -> Void
    ) async throws -> (host: Host, candidate: Candidate) {
        guard !candidates.isEmpty else { throw HostError.notPaired }
        let (events, sink) = AsyncStream<Event<Host>>.makeStream()
        var timers: [Task<Void, Never>] = []
        defer { for timer in timers { timer.cancel() } }
        var started = 0
        func startNext() {
            let index = started
            let candidate = candidates[index]
            started += 1
            Task {
                do {
                    let host = try await connect(candidate)
                    if case .terminated = sink.yield(.connected(index, host)) { await discard(host) }
                } catch {
                    sink.yield(.failed(index, error))
                }
            }
            if started < candidates.count {
                timers.append(Task {
                    try? await Task.sleep(for: probe)
                    if !Task.isCancelled { sink.yield(.waited(index)) }
                })
            }
        }

        startNext()
        var winner: (host: Host, candidate: Candidate)?
        var errors: [Int: any Error] = [:]
        for await event in events {
            switch event {
            case .connected(let index, let host):
                guard winner == nil else { await discard(host); continue }
                winner = (host, candidates[index])
                // Ends the stream once what is in it now is read: a later
                // connection is discarded by its own task.
                sink.finish()
            case .failed(let index, let error):
                errors[index] = error
                if errors.count == candidates.count { sink.finish() }
                else if winner == nil, index == started - 1, started < candidates.count { startNext() }
            case .waited(let index):
                if winner == nil, index == started - 1, started < candidates.count { startNext() }
            }
        }
        if let winner { return winner }
        try Task.checkCancellation()
        throw errors[0] ?? HostError.unreachable("No machine answered")
    }
}

/// The peers of each saved server, in one file next to servers.json.
public struct HubPeerStore: Sendable {
    public let file: URL

    public init(file: URL) {
        self.file = file
    }

    private func all() -> [UUID: [HubPeer]] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([UUID: [HubPeer]].self, from: data)) ?? [:]
    }

    public func peers(of server: UUID) -> [HubPeer] {
        all()[server] ?? []
    }

    /// Writes only when they changed.
    public func save(_ peers: [HubPeer], of server: UUID) throws {
        var all = all()
        guard all[server] != peers else { return }
        all[server] = peers.isEmpty ? nil : peers
        try JSONEncoder().encode(all).write(to: file, options: .atomic)
    }

    public func remove(_ server: UUID) throws {
        try save([], of: server)
    }
}
