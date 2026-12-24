import Testing
@testable import ETCore

/// The orders from Board #185, as IrohLink meets them.
@Suite struct SharedStartTests {
    private struct Failure: Error {}

    private actor Runs {
        var count = 0
        func next() -> Int {
            count += 1
            return count
        }
    }

    @Test func firstConnectAfterAFailedStart() async throws {
        let runs = Runs()
        let start = SharedStart<Int> {
            let run = await runs.next()
            if run == 1 { throw Failure() }
            return run
        }
        // start() at launch: the endpoint fails to start.
        await #expect(throws: Failure.self) { try await start.value() }
        // The first connect starts it again instead of getting that error.
        #expect(try await start.value() == 2)
    }

    @Test func aStartThatWorkedIsKept() async throws {
        let runs = Runs()
        let start = SharedStart<Int> { await runs.next() }
        #expect(try await start.value() == 1)
        #expect(try await start.value() == 1)
        #expect(await runs.count == 1)
    }

    @Test func callersShareOneRun() async throws {
        let runs = Runs()
        let start = SharedStart<Int> {
            try await Task.sleep(for: .milliseconds(50))
            return await runs.next()
        }
        async let first = start.value()
        async let second = start.value()
        #expect(try await [first, second] == [1, 1])
        #expect(await runs.count == 1)
    }
}
