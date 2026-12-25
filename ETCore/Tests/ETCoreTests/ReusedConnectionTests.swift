import Testing
@testable import ETCore

/// The share sheet's sends from Board #194.
@Suite struct ReusedConnectionTests {
    final class Host: Sendable {}

    @Test func sendReusesTheListingConnection() {
        var link = ReusedConnection<Host>()
        let listed = Host()
        link.keep(listed, for: "mac-mini")
        #expect(link.reuse(for: "mac-mini") === listed)
        #expect(link.reuse(for: "trigkey") == nil)
    }

    @Test func tryAgainConnectsAgainAfterAFailedSend() {
        var link = ReusedConnection<Host>()
        let listed = Host()
        link.keep(listed, for: "mac-mini")
        // The send on it fails (the connection dropped); Try Again must not
        // take the closed connection again.
        link.failed(listed)
        #expect(link.reuse(for: "mac-mini") == nil)
        #expect(link.host == nil)
    }

    @Test func aFailedFreshConnectionKeepsTheListingOne() {
        var link = ReusedConnection<Host>()
        let listed = Host()
        link.keep(listed, for: "mac-mini")
        // A send to another machine connected on its own and failed.
        link.failed(Host())
        #expect(link.reuse(for: "mac-mini") === listed)
    }
}
