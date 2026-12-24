import Testing
@testable import ETCore

/// The orders from Board #187, as the Copilot, the summary and Tighten meet
/// them.
@MainActor @Suite struct CurrentRunTests {
    /// A remote call: it ends when the test lets it, cancelled or not.
    private actor Call {
        private var done = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            if done { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func end() {
            done = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    @Test func cancelThenANewRun() async {
        let run = CurrentRun()
        let first = Call(), second = Call()
        run.start { await first.wait() }
        let cancelled = run.task
        run.cancel()
        run.start { await second.wait() }
        let started = run.started
        // The cancelled call comes back while the new one still works.
        await first.end()
        await cancelled?.value
        #expect(run.isRunning)
        #expect(run.started == started)
        await second.end()
    }

    @Test func aRunThatEndsClears() async {
        let run = CurrentRun()
        let call = Call()
        run.start { await call.wait() }
        #expect(run.isRunning && run.started != nil)
        let task = run.task
        await call.end()
        await task?.value
        #expect(!run.isRunning)
        #expect(run.started == nil)
    }

    @Test func cancelClearsAtOnce() async {
        let run = CurrentRun()
        let call = Call()
        run.start { await call.wait() }
        run.cancel()
        #expect(!run.isRunning)
        #expect(run.started == nil)
        await call.end()
    }

    @Test func untimedRunHasNoStart() async {
        let run = CurrentRun()
        let call = Call()
        run.start(timed: false) { await call.wait() }
        #expect(run.isRunning)
        #expect(run.started == nil)
        await call.end()
    }
}
