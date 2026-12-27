import ETCore
import Foundation
import Testing

/// A session file that is a tree (Pi): the follower shows the branch the
/// agent is at, and never a sibling's words to the page, Copilot or Speaker
/// (et-ios 010). The tree stand-in (TestReaders) selects as etd's reader does.
@MainActor @Suite struct BranchTests {
    private static func prompt(_ id: String, after parent: String?, _ text: String) -> String {
        #"{"id":"\#(id)","parent":\#(parent.map { "\"\($0)\"" } ?? "null"),"prompt":"\#(text)"}"#
    }

    private static func reply(_ id: String, after parent: String, _ text: String) -> String {
        #"{"id":"\#(id)","parent":"\#(parent)","text":"\#(text)"}"#
    }

    /// u1 → a1 → u2 → a2 ("left"), then /tree back to a1 and on: u3 → a3
    /// ("right"). The file ends on the right branch.
    private static let tree = [
        prompt("u1", after: nil, "Fix the build"), reply("a1", after: "u1", "Fixed."),
        prompt("u2", after: "a1", "Push it"), reply("a2", after: "u2", "left: pushed to main"),
        prompt("u3", after: "a1", "Open a branch instead"), reply("a3", after: "u3", "right: opened fix-build"),
    ]

    private func follower(_ archive: SimulatedArchive, machine: String = "m", tail: UInt64 = 512 * 1024) -> LogbookTranscript {
        LogbookTranscript(key: LogbookKey(machine: machine, sessionId: "s"), agent: "tree", tail: tail, wantsPrompt: false,
                          readers: TestReaders.make, archive: { archive }, log: { _ in })
    }

    private func until(_ done: @autoclosure () -> Bool, _ what: String = "") async throws {
        let deadline = Date.now.addingTimeInterval(10)
        while !done(), Date.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        try #require(done(), "\(what)")
    }

    private func words(_ t: LogbookTranscript) -> String { t.turns.map { $0.prompt + " " + $0.reply }.joined(separator: " | ") }

    @Test func theLastLineSaysTheBranch() async throws {
        let archive = SimulatedArchive(Self.tree)
        let t = follower(archive)
        t.start(size: await archive.size)
        try await until(t.complete)
        #expect(t.turns.map(\.id) == ["u1", "u3"])
        #expect(!words(t).contains("left"))
        #expect(t.onBranch && t.branch == nil)
        t.stop()
    }

    /// /tree with no new line: etd's leaf. Then back.
    @Test func aLeafShowsItsBranchOnly() async throws {
        let archive = SimulatedArchive(Self.tree)
        let t = follower(archive)
        let page = ReadPage(t)
        t.start(size: await archive.size)
        try await until(t.complete)
        t.select(leaf: "a2")
        #expect(t.turns.map(\.id) == ["u1", "u2"])
        #expect(t.branch == "a2" && t.onBranch)
        #expect(!words(t).contains("right"))
        #expect(page.lastReply == "left: pushed to main")
        t.select(leaf: "a3")
        #expect(t.turns.map(\.id) == ["u1", "u3"])
        #expect(page.lastReply == "right: opened fix-build")
        // Pi works again: its new lines say the branch.
        t.select(leaf: nil)
        await archive.append(Self.reply("a4", after: "a3", "right: and pushed"))
        try await until(t.turns.last?.reply.contains("and pushed") == true)
        #expect(!words(t).contains("left"))
        t.stop()
    }

    /// The leaf comes before the follower has read the stored lines: nothing
    /// is said until it is on that branch.
    @Test func noWordsBeforeTheBranchIsRead() async throws {
        // More than one chunk: the first ends on the other branch.
        let more = (0..<40).map { Self.reply("f\($0)", after: $0 == 0 ? "a3" : "f\($0 - 1)", "right: " + String(repeating: "x", count: 10_000)) }
        let archive = SimulatedArchive(Self.tree + more)
        let t = follower(archive)
        let page = ReadPage(t)
        t.select(leaf: "a2")
        #expect(!t.onBranch)
        t.start(size: await archive.size)
        var seen: [String] = []
        let deadline = Date.now.addingTimeInterval(10)
        while !(t.complete && t.onBranch), Date.now < deadline {
            seen.append(words(t))
            if page.lastReply != nil { seen.append("reply: " + (page.lastReply ?? "")) }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(t.complete && t.onBranch)
        #expect(!seen.contains { $0.contains("right") }, "\(seen)")
        #expect(t.turns.map(\.id) == ["u1", "u2"])
        #expect(page.lastReply == "left: pushed to main")
        t.stop()
    }

    /// The branch's entry is before the loaded tail: read from farther back,
    /// and show nothing of the branch that was left meanwhile.
    @Test func aLeafBeforeTheTailLoadsEarlier() async throws {
        let filler = (0..<40).map { Self.reply("f\($0)", after: $0 == 0 ? "a3" : "f\($0 - 1)", "right: " + String(repeating: "x", count: 200)) }
        let archive = SimulatedArchive(Self.tree + filler)
        let t = follower(archive, tail: 2048)
        t.start(size: await archive.size)
        try await until(t.complete)
        #expect(t.isPartial)
        #expect(!t.turns.contains { $0.id == "u2" })
        t.select(leaf: "a2")
        var seen: [String] = []
        let deadline = Date.now.addingTimeInterval(10)
        while !(t.complete && t.turns.contains { $0.id == "u2" }), Date.now < deadline {
            seen.append(words(t))
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(t.turns.map(\.id) == ["u1", "u2"], "\(words(t))")
        #expect(!seen.contains { $0.contains("right") })
        #expect(await archive.asked.count > 1)
        t.stop()
    }

    /// The app went to the background, or the connection broke: it goes on
    /// from the last line read, and each line comes once.
    @Test func aReconnectGoesOnWhereItWas() async throws {
        let archive = SimulatedArchive(Array(Self.tree.prefix(2)))
        let t = follower(archive)
        t.start(size: await archive.size)
        try await until(t.complete)
        t.stop()
        await archive.append(Self.prompt("u2", after: "a1", "Push it"))
        await archive.append(Self.reply("a2", after: "u2", "pushed"))
        t.resume(size: await archive.size)
        try await until(t.complete && t.turns.count == 2)
        #expect(t.turns.map(\.id) == ["u1", "u2"])
        #expect(t.turns.map(\.reply) == ["Fixed.", "pushed"])
        let asked = await archive.asked
        #expect(asked.count == 2 && asked[1] > 0)
        t.stop()
    }

    /// Two machines, each with a session of the same name and id: each
    /// page reads its own.
    @Test func sameNamesOnTwoMachines() async throws {
        let mac = SimulatedArchive([Self.prompt("u1", after: nil, "on the mac"), Self.reply("a1", after: "u1", "mac")])
        let pc = SimulatedArchive([Self.prompt("u1", after: nil, "on the pc"), Self.reply("a1", after: "u1", "pc")])
        let a = follower(mac, machine: "mac"), b = follower(pc, machine: "pc")
        a.start(size: await mac.size)
        b.start(size: await pc.size)
        try await until(a.complete && b.complete)
        #expect(a.key != b.key)
        #expect(a.turns.map(\.reply) == ["mac"])
        #expect(b.turns.map(\.reply) == ["pc"])
        a.stop()
        b.stop()
    }

    /// An agent of a newer etd: its lines are not read as another agent's.
    @Test func anUnknownAgentIsSaidAndNotGuessed() async throws {
        let archive = SimulatedArchive(Self.tree)
        let t = LogbookTranscript(key: LogbookKey(machine: "m", sessionId: "s"), agent: "later", wantsPrompt: false,
                                  readers: TestReaders.make, archive: { archive }, log: { _ in })
        t.start(size: await archive.size)
        try await until(t.error != nil)
        #expect(t.turns.isEmpty)
        #expect(t.error?.contains("cannot read Later") == true)
        t.stop()
    }
}
