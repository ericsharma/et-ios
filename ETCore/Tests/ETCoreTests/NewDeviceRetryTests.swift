import Testing
@testable import ETCore

@Suite struct NewDeviceRetryTests {
    @Test func notPairedInThisRun() {
        // Revoked, or paired long ago: show the refusal at once.
        #expect(!NewDeviceRetry.askAgain(pairedAgo: nil, asking: 0))
    }

    @Test func justPaired() {
        #expect(NewDeviceRetry.askAgain(pairedAgo: 1, asking: 0))
        #expect(NewDeviceRetry.askAgain(pairedAgo: 1, asking: 14.9))
        #expect(!NewDeviceRetry.askAgain(pairedAgo: 1, asking: 15))
    }

    @Test func pairedLongBeforeTheFirstAsk() {
        #expect(NewDeviceRetry.askAgain(pairedAgo: 59, asking: 0))
        #expect(!NewDeviceRetry.askAgain(pairedAgo: 60, asking: 0))
    }
}
