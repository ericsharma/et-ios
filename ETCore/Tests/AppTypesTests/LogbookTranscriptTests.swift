import ETCore
import Foundation
import Testing

/// The app's transcript follower over long lines (Board #344).
@MainActor @Suite struct LogbookTranscriptTests {
    /// The Read page's window, and the Logbook's.
    private nonisolated static let page: UInt64 = 512 * 1024, logbook: UInt64 = 3 * 1024 * 1024

    private static func prompt(_ id: String, _ text: String) -> String {
        #"{"type":"user","uuid":"\#(id)","message":{"role":"user","content":"\#(text)"}}"#
    }

    private static func reply(_ id: String, _ text: String) -> String {
        #"{"type":"assistant","uuid":"\#(id)","message":{"role":"assistant","content":[{"type":"text","text":"\#(text)"}]}}"#
    }

    /// A tool's output, `bytes` long with its newline.
    private static func output(_ bytes: Int) -> String {
        let start = #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t","content":""#, end = #""}]}}"#
        return start + String(repeating: "x", count: bytes - 1 - start.utf8.count - end.utf8.count) + end
    }

    /// The completion line of the report: 56 bytes with its newline.
    private static let done = #"{"type":"system","subtype":"turn_duration","ms":123456}"#

    private func follower(_ archive: SimulatedArchive, tail: UInt64) -> LogbookTranscript {
        LogbookTranscript(key: LogbookKey(machine: "m", sessionId: "s"), agent: "claude", tail: tail, wantsPrompt: tail == Self.logbook,
                          readers: TestReaders.make, archive: { archive }, log: { _ in })
    }

    @Test func theLogbooksWindow() { #expect(LogbookTranscript.tail == Self.logbook) }

    private func settled(_ transcript: LogbookTranscript) async throws {
        let deadline = Date.now.addingTimeInterval(20)
        while transcript.loadingEarlier || !transcript.complete, transcript.error == nil, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        try #require(transcript.error == nil)
        try #require(transcript.complete && !transcript.loading && !transcript.loadingEarlier)
    }

    /// Each request is farther back than the one before, and none comes later.
    private func expectStrictlyBack(_ archive: SimulatedArchive) async throws {
        let asked = await archive.asked
        #expect(zip(asked, asked.dropFirst()).allSatisfy { $0 > $1 }, "asked: \(asked)")
        try await Task.sleep(for: .milliseconds(60))
        #expect(await archive.asked == asked)
    }

    @Test func theReportedTranscriptReachesItsPrompt() async throws {
        #expect(Self.done.utf8.count + 1 == 56)
        let start = [Self.prompt("p1", "Fix the login test"), Self.reply("a1", "I look at it.")]
        let before = start.reduce(0) { $0 + $1.utf8.count + 1 }
        let archive = SimulatedArchive(start + [Self.output(810_000 - before), Self.done])
        let transcript = follower(archive, tail: Self.page)
        transcript.start(size: await archive.size)
        try await settled(transcript)
        #expect(await archive.asked.first == 285_768)
        try await expectStrictlyBack(archive)
        #expect(transcript.turns.map(\.id) == ["p1"])
        #expect(transcript.turns.first?.reply == "I look at it.")
        #expect(!transcript.isPartial)

        // It still follows, and each line comes once.
        await archive.append(Self.reply("a2", "Done."))
        let deadline = Date.now.addingTimeInterval(5)
        while transcript.turns.first?.parts.count != 2, Date.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        #expect(transcript.turns.first?.reply == "I look at it.\n\nDone.")
        transcript.stop()
    }

    @Test(arguments: [page, logbook])
    func aLineOfManyWindowsIsPassedByItself(tail: UInt64) async throws {
        // 15 MiB is the longest line etd takes.
        let long = tail == Self.page ? 5 * 1024 * 1024 : 15 * 1024 * 1024 - 100
        let archive = SimulatedArchive([Self.prompt("p1", "First"), Self.output(long), Self.done])
        let transcript = follower(archive, tail: tail)
        transcript.start(size: await archive.size)
        try await settled(transcript)
        try await expectStrictlyBack(archive)
        #expect(await archive.asked.count <= 6)
        #expect(transcript.turns.map(\.id) == ["p1"])
        transcript.stop()
    }

    @Test(arguments: [page, logbook])
    func loadEarlierPassesALongLine(tail: UInt64) async throws {
        let archive = SimulatedArchive([Self.prompt("p1", "First"), Self.reply("a1", "One"), Self.output(Int(tail) * 2),
                                        Self.prompt("p2", "Second"), Self.reply("a2", "Two")])
        let transcript = follower(archive, tail: tail)
        transcript.start(size: await archive.size)
        try await settled(transcript)
        #expect(transcript.turns.map(\.id) == ["p2"])
        #expect(transcript.isPartial)

        // One tap: the earlier prompt, once.
        transcript.loadEarlier()
        #expect(transcript.turns.map(\.id) == ["p2"], "the shown turns stay meanwhile")
        try await settled(transcript)
        try await expectStrictlyBack(archive)
        #expect(transcript.turns.map(\.id) == ["p1", "p2"])
        #expect(!transcript.isPartial)
        let asked = await archive.asked.count
        transcript.loadEarlier()
        #expect(await archive.asked.count == asked)
        transcript.stop()
    }

    @Test(arguments: [page, logbook])
    func aFirstLineLongerThanTheWindow(tail: UInt64) async throws {
        let words = String(repeating: "w", count: Int(tail) + 1000)
        let archive = SimulatedArchive([Self.prompt("p1", words), Self.reply("a1", "Read it.")])
        let transcript = follower(archive, tail: tail)
        transcript.start(size: await archive.size)
        try await settled(transcript)
        // A page takes the reply without its prompt; the Logbook wants the prompt.
        if tail == Self.page {
            #expect(transcript.turns.map(\.id) == [Transcript.leadingTurnID])
            transcript.loadEarlier()
            try await settled(transcript)
        }
        try await expectStrictlyBack(archive)
        #expect(transcript.turns.map(\.id) == ["p1"])
        #expect(!transcript.isPartial)
        transcript.stop()
    }

    @Test func aLastLineLongerThanTheWindow() async throws {
        let archive = SimulatedArchive([Self.prompt("p1", "First"), Self.reply("a1", String(repeating: "r", count: 2 * 1024 * 1024))])
        let transcript = follower(archive, tail: Self.page)
        transcript.start(size: await archive.size)
        try await settled(transcript)
        try await expectStrictlyBack(archive)
        #expect(transcript.turns.map(\.id) == ["p1"])
        transcript.stop()
    }

    @Test func aFirstLineTooLongForAFrameEndsTheSearch() async throws {
        // The archive cannot send it: nothing is before the rest.
        let archive = SimulatedArchive([Self.output(700_000), Self.done], frame: 600_000)
        let transcript = follower(archive, tail: Self.page)
        transcript.start(size: await archive.size)
        try await settled(transcript)
        try await expectStrictlyBack(archive)
        #expect(await archive.asked.last == 0)
        #expect(transcript.turns.isEmpty)
        #expect(!transcript.isPartial)
        transcript.stop()
    }

    @Test func ordinaryLinesLoadOneWindowAtATime() async throws {
        let lines = (0..<400).flatMap { [Self.prompt("p\($0)", "Prompt \($0)"), Self.reply("a\($0)", String(repeating: "y", count: 5000))] }
        let archive = SimulatedArchive(lines)
        let transcript = follower(archive, tail: Self.page)
        let size = await archive.size
        transcript.start(size: size)
        try await settled(transcript)
        let first = transcript.turns.count
        #expect(transcript.startOffset > size - Self.page && transcript.startOffset < size - Self.page + 6000)
        transcript.loadEarlier()
        try await settled(transcript)
        #expect(await archive.asked == [size - Self.page, size - 2 * Self.page])
        #expect(transcript.turns.count > first)
        #expect(Set(transcript.turns.map(\.id)).count == transcript.turns.count)
        transcript.stop()
    }
}
