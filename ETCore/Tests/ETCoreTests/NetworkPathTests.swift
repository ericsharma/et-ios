import Testing
@testable import ETCore

@Suite struct NetworkPathTests {
    @Test func aMachineSaysHowItIsReached() {
        #expect(NetworkPath.line(path: "direct", relays: [], machine: true) == "direct · n0's relays")
        #expect(NetworkPath.line(path: "relay", relays: ["https://relay.ericsharma.xyz./"], machine: true)
            == "through a relay · relay.ericsharma.xyz")
        #expect(NetworkPath.line(path: nil, relays: ["https://a.example/", "https://b.example"], machine: true)
            == "not connected · a.example, b.example")
    }

    @Test func aDeviceHasNoPathOfOurs() {
        #expect(NetworkPath.line(path: nil, relays: [], machine: false) == "n0's relays")
    }

    @Test func aRelayThatIsNoURLStaysAsItIs() {
        #expect(NetworkPath.line(path: "direct", relays: ["relay one"], machine: true) == "direct · relay one")
    }
}
