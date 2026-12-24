import Testing
@testable import ETCore

/// The orders from Board #171, as SessionController meets them.
@Suite struct ConnectRunsTests {
    @Test func leftWhileConnecting() {
        var runs = ConnectRuns()
        let run = runs.start()
        // The owner leaves the server (or the app goes to the background)
        // while iroh connects; the connect ends later.
        runs.stop()
        #expect(!runs.isCurrent(run))
        #expect(runs.current == nil)
    }

    @Test func oldAttemptFailsDuringAReconnect() {
        var runs = ConnectRuns()
        let old = runs.start()
        // reconnect(): closeConnection, then a new attempt.
        runs.stop()
        let new = runs.start()
        // The old attempt's error must not schedule a reconnect over the new one.
        #expect(!runs.isCurrent(old))
        #expect(runs.isCurrent(new))
    }

    @Test func newAttemptWithoutADisconnect() {
        var runs = ConnectRuns()
        let first = runs.start()
        let second = runs.start()
        #expect(!runs.isCurrent(first))
        #expect(runs.isCurrent(second))
    }

    @Test func anIDIsNeverGivenTwice() {
        var runs = ConnectRuns()
        let first = runs.start()
        runs.stop()
        #expect(runs.start() != first)
        #expect(!runs.isCurrent(first))
    }
}
