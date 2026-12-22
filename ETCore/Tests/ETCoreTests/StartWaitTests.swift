import Testing
@testable import ETCore

@Suite struct StartWaitTests {
    @Test func nothingConnecting() {
        #expect(!StartWait.keepWaiting(waited: 0, connecting: [], needed: ["air"]))
    }

    @Test func onlyOtherMachinesConnecting() {
        #expect(StartWait.keepWaiting(waited: 0.9, connecting: ["air"], needed: []))
        #expect(!StartWait.keepWaiting(waited: 1, connecting: ["air"], needed: []))
    }

    @Test func neededMachineConnecting() {
        #expect(StartWait.keepWaiting(waited: 4.9, connecting: ["air", "gmktec"], needed: ["gmktec"]))
        #expect(!StartWait.keepWaiting(waited: 5, connecting: ["air", "gmktec"], needed: ["gmktec"]))
    }

    @Test func neededMachineConnectedOtherNot() {
        // A sleeping laptop does not hold up the session on the screen.
        #expect(!StartWait.keepWaiting(waited: 1, connecting: ["air"], needed: ["gmktec"]))
    }
}
