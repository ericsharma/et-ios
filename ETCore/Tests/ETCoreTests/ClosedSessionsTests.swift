import Testing
@testable import ETCore

/// Home's Restore row, the same on the iPhone and the Mac (plans/007).
@Suite struct ClosedSessionsTests {
    static let show = MmCheckpointTests.show
    static let all: Set<String> = ["shell", "claude", "gmktec/shell", "trigkey/sweep", "mac-mini/claude"]

    @Test func whatIsNotRunning() {
        var state = ClosedSessionsState()
        state.read(show: Self.show, hub: "trigkey", running: ["shell", "claude", "trigkey/sweep"], unanswered: [])
        #expect(state.missing?.checkpoint.savedAgo == "3m")
        #expect(state.missing?.sessions.map(\.target) == ["gmktec/shell", "mac-mini/claude"])
        state.read(show: Self.show, hub: "trigkey", running: Self.all, unanswered: [])
        #expect(state.missing == nil)
    }

    @Test func aMachineThatDoesNotAnswerMissesNothing() {
        var state = ClosedSessionsState()
        state.read(show: Self.show, hub: "trigkey", running: ["claude", "trigkey/sweep"], unanswered: ["gmktec", "mac-mini", "trigkey"])
        // The hub's own bare names count as the hub's.
        #expect(state.missing == nil)
    }

    @Test func hiddenStaysClosedWhileTheCheckpointHasIt() {
        var state = ClosedSessionsState()
        state.read(show: Self.show, hub: "trigkey", running: ["shell", "claude", "trigkey/sweep"], unanswered: [])
        state.hide()
        #expect(state.missing == nil)
        state.read(show: Self.show, hub: "trigkey", running: ["shell", "claude", "trigkey/sweep"], unanswered: [])
        #expect(state.missing == nil)
        // A checkpoint without it forgets it: next time it is offered again.
        let one = "1 session, saved 1m ago\nshell a login shell in /home/eric\n"
        state.read(show: one, hub: "trigkey", running: ["shell"], unanswered: [])
        state.read(show: Self.show, hub: "trigkey", running: ["shell", "claude", "trigkey/sweep"], unanswered: [])
        #expect(state.missing?.sessions.map(\.target) == ["gmktec/shell", "mac-mini/claude"])
    }

    @Test func endedHereIsNotOffered() {
        var state = ClosedSessionsState()
        state.ended("shell", on: "trigkey", hub: "trigkey")
        state.ended("claude", on: "mac-mini", hub: "trigkey")
        state.read(show: Self.show, hub: "trigkey", running: ["claude", "trigkey/sweep"], unanswered: [])
        #expect(state.missing?.sessions.map(\.target) == ["gmktec/shell"])
    }

    @Test func unreadableOutputIsToldOnce() {
        var state = ClosedSessionsState()
        var told: [Bool] = []
        for output in ["garbage", "garbage", "nothing has been checkpointed\n", "garbage"] {
            told.append(state.read(show: output, hub: "trigkey", running: [], unanswered: []))
        }
        #expect(told == [true, false, false, true])
        #expect(state.missing == nil)
    }

    @Test func runningAsTheCheckpointSpellsIt() {
        let running = ClosedSessionsState.running([("trigkey", ["shell", "claude"]), ("gmktec", ["shell"])], hub: "trigkey")
        #expect(running == ["shell", "claude", "gmktec/shell"])
    }

    @Test func restoreText() {
        #expect(ClosedSessionsState.restoreText("\u{1B}[1mstarted 2\u{1B}[0m\n", exitCode: 0) == "started 2")
        #expect(ClosedSessionsState.restoreText("  \n", exitCode: 1) == "No output\n\n(exit 1)")
    }
}
