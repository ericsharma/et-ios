import Foundation
import Testing
@testable import ETCore

/// etd's own examples (crates/etd/src/logbook/fixtures/): each agent tells
/// one story. The owner asks to fix the build, a command fails, an edit is
/// refused, the agent asks whether to push, the owner says yes and stops it.
struct AgentTranscriptTests {
    static let agents = ["codex", "gemini", "grok", "antigravity"]

    static func lines(_ agent: String) throws -> [String] {
        let url = try #require(Bundle.module.url(forResource: agent, withExtension: "jsonl", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    /// etd's `Event::id` of each prompt: "Send to session" names turns by them.
    static let ids = [
        "codex": ["2026-12-25T10:00:01.000Z", "m2"],
        "gemini": ["m1", "m6"],
        "grok": ["s-2", "s-14"],
        "antigravity": ["1@2026-12-25T10:00:01Z", "10@2026-12-25T10:00:10Z"],
    ]

    @Test(arguments: agents) func eachAgentTellsTheSameStory(agent: String) throws {
        let turns = Transcript.parse(lines: try Self.lines(agent), agent: agent)
        #expect(turns.map(\.id) == Self.ids[agent])
        #expect(turns.map(\.prompt) == ["Fix the build", "yes"])
        #expect(turns.map(\.reply) == ["On it.\n\nFixed. Should I push it?", ""])
        #expect(turns[0].timestamp == Date(timeIntervalSince1970: 1_798_192_801))
        #expect(turns[0].tools.map(\.summary) == ["make", "Makefile"])
        #expect(turns[0].tools.map(\.isError) == [true, true])
        #expect(turns[0].tools.allSatisfy { $0.output?.isEmpty == false })
        #expect(turns[0].tools[0].output?.contains("no rule") == true)
        #expect(turns[0].parts.count == 3)
        #expect(turns[0].parts[1] == .tools(0..<2))
        #expect(turns[0].ended)
        // Still running when the owner stopped it.
        #expect(turns[1].tools.map(\.summary) == ["git push"])
        #expect(turns[1].tools[0].output == nil)
        // Nothing is known of what Antigravity writes for a stop.
        #expect(turns[1].ended == (agent != "antigravity"))
    }

    @Test(arguments: agents) func theirLinesSayWhoseTheyAre(agent: String) throws {
        let lines = try Self.lines(agent)
        #expect(Transcript.agent(of: lines) == agent)
        #expect(Transcript.agent(of: Array(lines.dropFirst(3))) == agent)
        #expect(Transcript.parse(lines: lines) == Transcript.parse(lines: lines, agent: agent))
    }

    @Test func claudesLinesAreClaudes() throws {
        let url = try #require(Bundle.module.url(forResource: "logbook", withExtension: "jsonl", subdirectory: "Fixtures"))
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(Transcript.agent(of: lines) == "claude")
        #expect(Transcript.agent(of: TranscriptTests.lines) == "claude")
        #expect(Transcript.agent(of: []) == "claude")
    }

    /// The tail of a file, from the line after the first prompt.
    @Test(arguments: [("codex", 6), ("gemini", 3), ("grok", 2), ("antigravity", 1)])
    func leadingKeepsRepliesBeforeTheFirstPrompt(agent: String, cut: Int) throws {
        let tail = Array(try Self.lines(agent).dropFirst(cut))
        let turns = Transcript.parse(lines: tail, leading: true, agent: agent)
        #expect(turns.map(\.id) == [Transcript.leadingTurnID, Self.ids[agent]![1]])
        #expect(turns[0].reply == "On it.\n\nFixed. Should I push it?")
        #expect(turns[0].tools.count == 2)
        #expect(Transcript.parse(lines: tail, agent: agent).map(\.id) == [Self.ids[agent]![1]])
    }

    @Test(arguments: agents) func gapsAndBrokenLinesAreLeftOut(agent: String) throws {
        let lines = try Self.lines(agent)
        let odd = [#"{"type":"etd-gap","skipped":9}"#, "null", "[1]", #"{"type":7}"#, #""x""#, #"{"type":"#]
        #expect(Transcript.parse(lines: odd + lines, agent: agent) == Transcript.parse(lines: lines, agent: agent))
    }

    @Test func geminiWritesAMessageAgain() {
        let message = { (text: String, calls: String) in
            #"{"id":"m2","timestamp":"2026-12-25T10:00:02.000Z","type":"gemini","content":"\#(text)","toolCalls":[\#(calls)]}"#
        }
        let call = #"{"id":"c1","name":"read_file","args":{"absolute_path":"/a"},"status":"success","result":[{"functionResponse":{"response":{"output":"x"}}}]}"#
        let turns = Transcript.parse(lines: [
            #"{"id":"m1","timestamp":"2026-12-25T10:00:01.000Z","type":"user","content":[{"text":"Read a"}]}"#,
            message("Reading", ""),
            message("Reading it.", call),
            message("Reading it.", call),
        ], agent: "gemini")
        #expect(turns.count == 1)
        #expect(turns[0].reply == "Reading it.")
        #expect(turns[0].parts == [.text(id: "m2", "Reading it."), .tools(0..<1)])
        #expect(turns[0].tools == [Transcript.ToolCall(id: "c1", name: "read_file", summary: "/a", output: "x")])
    }

    @Test func codexSaysHowACallWent() {
        #expect(Transcript.codexOutput("Exit code: 0\nWall time: 0.1 seconds\nOutput:\nok") == ("ok", false))
        #expect(Transcript.codexOutput("Exit code: 101\nOutput:\nerror: x") == ("error: x", true))
        #expect(Transcript.codexOutput("Wall time: 1\nProcess exited with code 2\nOutput:\n").1)
        // The program's own words are not Codex's.
        #expect(Transcript.codexOutput("Exit code: 0\nOutput:\nExit code: 1").1 == false)
        #expect(Transcript.codexOutput("exec command rejected by user").1)
        #expect(Transcript.codexOutput(#"{"output":"boom","metadata":{"exit_code":1}}"#) == ("boom", true))
        #expect(Transcript.codexOutput([["type": "input_text", "text": "seen"]]) == ("seen", false))
        #expect(Transcript.codexArguments(["command": ["bash", "-lc", "ls -a"]])["command"] as? String == "ls -a")
        #expect(Transcript.codexArguments(["cmd": ["git", "status"]])["command"] as? String == "git status")
    }

    @Test func slashCommandsAreNotPaths() {
        #expect(Transcript.isCommand("/chat save x") && Transcript.isCommand("/compress"))
        #expect(!Transcript.isCommand("/home/x is full") && !Transcript.isCommand("/ is full") && !Transcript.isCommand("no /chat"))
    }
}
