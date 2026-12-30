import Foundation
import Testing
@testable import ETCore

/// Which machine stands in while the saved hub sleeps (plans/005 step 5).
@Suite struct HubFailoverTests {
    static let hub = ServerConfig(host: "trigkey", irohEndpointId: "hub", irohRelayURL: "https://hub.relay/")

    static func peer(_ name: String, id: String? = nil, machine: Bool? = true, managed: Bool? = false) -> HubPeer {
        HubPeer(endpointId: id ?? name, name: name, relays: ["https://\(name).relay/"], isMachine: machine, managed: managed)
    }

    static func names(_ peers: [HubPeer]) -> [String?] {
        HubFailover.candidates(primary: hub, peers: peers).map(\.name)
    }

    // MARK: candidates

    @Test func theSavedHubFirstThenPeersByName() {
        let candidates = HubFailover.candidates(primary: Self.hub, peers: [
            Self.peer("mac-mini"), Self.peer("gmktec"), Self.peer("box10"), Self.peer("box9"),
        ])
        #expect(candidates.map(\.name) == [nil, "box9", "box10", "gmktec", "mac-mini"])
        #expect(candidates[0] == HubFailover.Candidate(endpointId: "hub", relayURL: "https://hub.relay/", name: nil))
        #expect(!candidates[0].isPeer)
        #expect(candidates[1] == HubFailover.Candidate(endpointId: "box9", relayURL: "https://box9.relay/", name: "box9"))
    }

    @Test func neverAManagedMachineADeviceOrOneOfUnknownKind() {
        #expect(Self.names([
            Self.peer("dads-mac", managed: true), Self.peer("older", managed: nil), Self.peer("iPhone", machine: false),
            Self.peer("unknown", machine: nil), Self.peer("gmktec"),
        ]) == [nil, "gmktec"])
    }

    @Test func eachMachineOnce() {
        // The hub under its network name, and one endpoint twice.
        #expect(Self.names([Self.peer("trigkey", id: "hub"), Self.peer("gmktec"), Self.peer("gmktec-old", id: "gmktec")])
            == [nil, "gmktec"])
    }

    @Test func noPeersTheHubAlone() {
        #expect(Self.names([]) == [nil])
    }

    @Test func noneWithoutASavedHub() {
        #expect(HubFailover.candidates(primary: ServerConfig(host: "trigkey"), peers: [Self.peer("gmktec")]).isEmpty)
    }

    @Test func aRecordWithoutTheKindIsNoStandIn() throws {
        let saved = Data(#"{"endpointId":"e1","name":"gmktec","relays":[]}"#.utf8)
        let peer = try JSONDecoder().decode(HubPeer.self, from: saved)
        #expect(peer.isMachine == nil && peer.managed == nil)
        #expect(!peer.mayStandIn)
        #expect(Self.names([peer]) == [nil])
    }

    @Test func theBanner() {
        #expect(HubFailover.banner(peer: "gmktec", hub: "trigkey") == "via gmktec (trigkey is asleep)")
    }

    // MARK: first

    /// Machines that answer, fail or sleep, after a while; what was tried
    /// and what was closed because another one won.
    actor Machines {
        enum Answer { case answers(Duration), fails(Duration), sleeps }
        let answers: [String: Answer]
        private(set) var tried: [String] = []
        private(set) var discarded: [String] = []

        init(_ answers: [String: Answer]) {
            self.answers = answers
        }

        func connect(_ candidate: HubFailover.Candidate) async throws -> String {
            tried.append(candidate.endpointId)
            // A connect does not stop when its task is cancelled.
            switch answers[candidate.endpointId] ?? .sleeps {
            case .answers(let after):
                try? await Task.sleep(for: after)
                return candidate.endpointId
            case .fails(let after):
                try? await Task.sleep(for: after)
                throw HostError.unreachable(candidate.endpointId)
            case .sleeps:
                try? await Task.sleep(for: .seconds(30))
                throw HostError.unreachable("asleep")
            }
        }

        func discard(_ host: String) { discarded.append(host) }

        /// Waits up to 5 s for `discarded` to be `expected`.
        func discarded(_ expected: [String]) async -> Bool {
            for _ in 0..<100 where discarded != expected { try? await Task.sleep(for: .milliseconds(50)) }
            return discarded == expected
        }
    }

    static let both = HubFailover.candidates(primary: hub, peers: [peer("gmktec")])

    static func first(_ machines: Machines, _ candidates: [HubFailover.Candidate] = both,
                      probe: Duration) async throws -> (host: String, candidate: HubFailover.Candidate) {
        try await HubFailover.first(of: candidates, probe: probe) { try await machines.connect($0) }
            discard: { await machines.discard($0) }
    }

    @Test func theHubAnswersAndNoPeerIsTried() async throws {
        let machines = Machines(["hub": .answers(.milliseconds(10)), "gmktec": .answers(.milliseconds(10))])
        let result = try await Self.first(machines, probe: .seconds(2))
        #expect(result.host == "hub")
        #expect(!result.candidate.isPeer)
        #expect(await machines.tried == ["hub"])
    }

    @Test func theHubSleepsAndAPeerStandsIn() async throws {
        let machines = Machines(["hub": .sleeps, "gmktec": .answers(.milliseconds(10))])
        let result = try await Self.first(machines, probe: .milliseconds(100))
        #expect(result.host == "gmktec")
        #expect(result.candidate.name == "gmktec")
        #expect(await machines.tried == ["hub", "gmktec"])
    }

    @Test func aHubThatFailsDoesNotWaitForTheProbe() async throws {
        let machines = Machines(["hub": .fails(.milliseconds(10)), "gmktec": .answers(.milliseconds(10))])
        let started = ContinuousClock.now
        let result = try await Self.first(machines, probe: .seconds(20))
        #expect(result.host == "gmktec")
        #expect(ContinuousClock.now - started < .seconds(10))
    }

    @Test func theHubStillWinsWhenItAnswersFirst() async throws {
        // The peer starts at 100 ms, the hub answers at 300 ms, the peer at 2.1 s.
        let machines = Machines(["hub": .answers(.milliseconds(300)), "gmktec": .answers(.seconds(2))])
        let result = try await Self.first(machines, probe: .milliseconds(100))
        #expect(result.host == "hub")
        #expect(await machines.discarded(["gmktec"]))
    }

    @Test func aHubThatAnswersLateIsClosed() async throws {
        let machines = Machines(["hub": .answers(.seconds(1)), "gmktec": .answers(.milliseconds(10))])
        let result = try await Self.first(machines, probe: .milliseconds(100))
        #expect(result.host == "gmktec")
        #expect(await machines.discarded(["hub"]))
    }

    @Test func whenAllFailTheHubsError() async {
        let machines = Machines(["hub": .fails(.milliseconds(10)), "gmktec": .fails(.milliseconds(50))])
        await #expect(throws: HostError.unreachable("hub")) { try await Self.first(machines, probe: .milliseconds(100)) }
        #expect(await machines.tried == ["hub", "gmktec"])
    }

    @Test func theHubAlone() async {
        let machines = Machines(["hub": .fails(.milliseconds(10))])
        await #expect(throws: HostError.unreachable("hub")) {
            try await Self.first(machines, HubFailover.candidates(primary: Self.hub, peers: []), probe: .milliseconds(10))
        }
    }

    // MARK: HubPeerStore

    @Test func peersPerServer() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hub-peers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = HubPeerStore(file: file)
        let one = UUID(), two = UUID()
        #expect(store.peers(of: one).isEmpty)
        try store.save([Self.peer("gmktec")], of: one)
        try store.save([Self.peer("mac-mini")], of: two)
        #expect(store.peers(of: one) == [Self.peer("gmktec")])
        #expect(HubPeerStore(file: file).peers(of: two) == [Self.peer("mac-mini")])
        try store.remove(one)
        #expect(store.peers(of: one).isEmpty)
        #expect(store.peers(of: two) == [Self.peer("mac-mini")])
    }
}
