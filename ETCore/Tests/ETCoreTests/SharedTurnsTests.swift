import Foundation
import Testing
@testable import ETCore

/// etd's turns of its fixtures (Vendor/etd's crates/et-link/tests/fixtures/
/// transcripts, docs/TRANSCRIPTS.md), as the app shows them. The same files
/// test etd's reader and EtLink's. Each agent but Claude Code tells one story:
/// the owner asks to fix the build, a command fails, an edit is refused, the
/// agent asks whether to push, the owner says yes and stops it.
struct SharedTurnsTests {
    static let agents = ["claude", "codex", "gemini", "grok", "antigravity", "pi"]
    static let story = agents.filter { $0 != "claude" }

    static func fixture(_ name: String) throws -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("Vendor/etd/crates/et-link/tests/fixtures/transcripts/\(name)")
        try #require(FileManager.default.fileExists(atPath: file.path), "No \(file.path). Run: git submodule update --init Vendor/etd")
        return file
    }

    static func shared() throws -> [String: [SharedTurn]] {
        try JSONDecoder().decode([String: [SharedTurn]].self, from: Data(contentsOf: fixture("turns.json")))
    }

    static func turns(_ agent: String) throws -> [Transcript.Turn] {
        try #require(try shared()[agent]).map(Transcript.Turn.init)
    }

    static func lines(_ agent: String) throws -> [String] {
        try String(contentsOf: fixture("\(agent).jsonl"), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    @Test func everyAgentHasItsTurns() throws {
        #expect(Set(try Self.shared().keys) == Set(Self.agents))
    }

    @Test(arguments: story) func eachAgentTellsTheSameStory(agent: String) throws {
        let turns = try Self.turns(agent)
        #expect(turns.map(\.prompt) == ["Fix the build", "yes"])
        #expect(turns[0].reply == "On it.\n\nFixed. Should I push it?")
        #expect(turns[0].timestamp == Date(timeIntervalSince1970: 1_798_192_801))
        #expect(turns[0].tools.map(\.summary) == ["make", "Makefile"])
        // Failed, and refused by the owner.
        #expect(turns[0].tools.map(\.isError) == [true, true])
        #expect(turns[0].tools.allSatisfy { $0.output?.isEmpty == false })
        #expect(turns[0].parts.prefix(3).map(Self.kind) == ["text", "tools 0..<2", "text"])
        #expect(turns[0].ended)
        // Still running when the owner stopped it.
        #expect(turns[1].tools.map(\.summary) == ["git push"])
        #expect(turns[1].tools[0].output == nil)
        #expect(turns[1].reply.isEmpty)
        // Ids are unique, so a page can draw each part once.
        let ids = turns.flatMap { turn in turn.parts.map(Self.id) }
        #expect(Set(ids).count == ids.count)
    }

    /// A stop is a part where the agent writes one: on the page, never in a
    /// reply that Copilot or Speaker read.
    @Test(arguments: agents) func stopsAndCompactionsAreMarks(agent: String) throws {
        let marks = try Self.turns(agent).flatMap { $0.parts.compactMap { if case .mark(_, let mark, _) = $0 { mark } else { nil } } }
        if agent == "pi" { #expect(marks.contains(.compacted)) }
        if agent != "antigravity" { #expect(marks.contains(.interrupted)) }
        #expect(try Self.turns(agent).allSatisfy { !$0.reply.contains("interrupted") })
    }

    /// Claude Code's: the tests pass, the owner stops it, then asks to commit.
    @Test func claudeRunsTheTests() throws {
        let turns = try Self.turns("claude")
        #expect(turns.map(\.id) == ["p1", "p2"])
        #expect(turns[0].reply == "Running them.\n\nAll 12 pass.")
        #expect(turns[0].tools.map(\.isError) == [false, true])
        #expect(turns[0].parts.map(Self.kind) == ["text", "tools 0..<2", "text", "interrupted"])
        #expect(turns[0].ended && !turns[1].ended)
        #expect(turns[1].tools.map(\.output) == [nil])
    }

    /// Pi's file is a tree: its turns go on from their parent, and the
    /// fixture's sibling (the "abandoned" branch) is never in them.
    @Test func piShowsOneBranch() throws {
        let turns = try Self.turns("pi")
        #expect(turns.allSatisfy { $0.parent != nil })
        let lines = try Self.lines("pi")
        let siblings = lines.filter { $0.contains("\"type\":\"message\"") }.count
        #expect(siblings > turns.flatMap(\.parts).count / 2)
        let text = turns.map { $0.prompt + $0.reply }.joined()
        for line in lines where line.contains("sibling") || line.contains("abandoned") {
            #expect(!text.contains("abandoned"), "\(line.prefix(80))")
        }
    }

    /// Until the Logbook says whose they are.
    @Test(arguments: agents) func theirLinesSayWhoseTheyAre(agent: String) throws {
        let lines = try Self.lines(agent)
        #expect(Transcript.agent(of: lines) == agent)
        #expect(Transcript.agent(of: Array(lines.dropFirst(3))) == agent)
    }

    @Test func aChangeReplacesTheTurnsFromItsFirst() {
        let a = Transcript.Turn(id: "a", prompt: "1", reply: ""), b = Transcript.Turn(id: "b", prompt: "2", reply: "")
        let c = Transcript.Turn(id: "c", prompt: "3", reply: "")
        #expect(TurnChange(first: 1, turns: [c]).applied(to: [a, b]).map(\.id) == ["a", "c"])
        #expect(TurnChange(first: 2, turns: []).applied(to: [a, b]).map(\.id) == ["a", "b"])
        #expect(TurnChange(first: 5, turns: [c]).applied(to: [a, b]).map(\.id) == ["a", "b", "c"])
        #expect(TurnChange(first: 0, turns: [c], reset: true).applied(to: [a, b]).map(\.id) == ["c"])
    }

    @Test func partsDecodeAsEtLinkWritesThem() throws {
        let json = #"""
        [{"id":"u","parent":null,"prompt":"p","note":true,"time_ms":null,"ended":false,"model":null,"context":null,"parts":[
          {"id":"g","entry":"","time_ms":null,"content":"gap"},
          {"id":"c","entry":"c","time_ms":5,"content":{"compacted":{"trigger":"auto"}}},
          {"id":"t","entry":"e","time_ms":null,"content":{"tool":{"name":"bash","summary":"ls","outcome":"denied","output":"no"}}}]}]
        """#
        let turn = try #require(try JSONDecoder().decode([SharedTurn].self, from: Data(json.utf8)).first)
        #expect(turn.note)
        #expect(turn.parts.map(\.content) == [.gap, .compacted(trigger: "auto"),
                                              .tool(name: "bash", summary: "ls", outcome: .denied, output: "no")])
        let shown = Transcript.Turn(turn)
        #expect(shown.note && !shown.hasContent == false)
        #expect(shown.parts.count == 3)
    }

    /// Before the app's own parsers of Codex, Gemini CLI, Grok Build and
    /// Antigravity CLI were retired (et-ios 010), they read etd's fixtures
    /// to the same prompts, replies and tools, with the differences that
    /// docs/TRANSCRIPTS.md names. Claude Code's parser stays: the app reads
    /// a Claude transcript on its own machine when the archive cannot.
    @Test func claudesOwnParserReadsTheSameStory() throws {
        let old = Transcript.parse(lines: try Self.lines("claude"))
        let new = try Self.turns("claude")
        #expect(old.map(\.id) == new.map(\.id))
        #expect(old.map(\.prompt) == new.map(\.prompt))
        #expect(old.map(\.reply) == new.map(\.reply))
        #expect(old.map { $0.tools.map(\.id) } == new.map { $0.tools.map(\.id) })
        #expect(old.map { $0.tools.map(\.summary) } == new.map { $0.tools.map(\.summary) })
        #expect(old.map { $0.tools.map(\.output) } == new.map { $0.tools.map(\.output) })
        // On purpose: etd keeps a finished turn ended when the next prompt
        // comes, and says a stop, a compaction and a gap.
        #expect(new[0].ended)
    }

    static func kind(_ part: Transcript.Part) -> String {
        switch part {
        case .text: "text"
        case .tools(let range): "tools \(range.lowerBound)..<\(range.upperBound)"
        case .mark(_, let mark, _): "\(mark)"
        }
    }

    static func id(_ part: Transcript.Part) -> String {
        switch part {
        case .text(let id, _), .mark(let id, _, _): id
        case .tools(let range): "tools \(range)"
        }
    }
}
