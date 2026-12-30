@testable import AppShared
import ETCore
import EtLink
import Foundation
import Testing

/// The app's adapter of et-link's `NetworkMember` (App/Shared/Iroh.swift), on
/// etd's network-info.json (Board #427): a managed machine says so, and hub
/// failover never picks it (plans/005).
@Suite struct NetworkAdapterTests {
    struct Expected: Decodable {
        struct Member: Decodable {
            var endpoint_id, name: String
            var is_machine, managed: Bool
            var relay_urls: [String]
        }
        var members: [Member]
    }

    static func members() throws -> [NetworkMember] {
        try JSONDecoder().decode(Expected.self, from: Fixture.data("network-info.json")).members.map {
            NetworkMember(endpointId: $0.endpoint_id, name: $0.name, isMachine: $0.is_machine, managed: $0.managed,
                          relayUrls: $0.relay_urls)
        }
    }

    @Test func everyFieldOfAMember() throws {
        for member in try Self.members() {
            let net = NetMember(member)
            #expect(net.endpointId == member.endpointId)
            #expect(net.name == member.name)
            #expect(net.isMachine == member.isMachine)
            #expect(net.managed == member.managed)
            #expect(net.relayUrls == member.relayUrls)
        }
    }

    @Test func oneManagedMachine() throws {
        let members = try Self.members().map(NetMember.init)
        #expect(members.filter(\.managed).map(\.name) == ["dads-mac"])
    }
}
