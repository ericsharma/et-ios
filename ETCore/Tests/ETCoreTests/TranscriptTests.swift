import Foundation
import Testing
@testable import ETCore

struct TranscriptTests {
    static let lines = [
        #"{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":"<local-command-caveat>x</local-command-caveat>"},"isMeta":true,"uuid":"m1","timestamp":"2026-10-19T19:21:52.230Z"}"#,
        #"{"parentUuid":"a","isSidechain":false,"type":"user","message":{"role":"user","content":"<command-name>/clear</command-name>"},"uuid":"c1","timestamp":"2026-10-19T19:21:53.230Z"}"#,
        #"{"parentUuid":"b","isSidechain":false,"type":"user","message":{"role":"user","content":"Read the E.T. app and say \"hi\""},"uuid":"u1","timestamp":"2026-10-19T19:22:00.000Z"}"#,
        #"{"parentUuid":"u1","isSidechain":false,"message":{"model":"m","id":"x","type":"message","role":"assistant","content":[{"type":"text","text":"Reading now."}]},"type":"assistant","uuid":"a1","timestamp":"2026-10-19T19:22:01.000Z"}"#,
        #"{"parentUuid":"a1","isSidechain":true,"message":{"role":"assistant","content":[{"type":"text","text":"subagent noise"}]},"type":"assistant","uuid":"s1"}"#,
        #"{"parentUuid":"a1","isSidechain":false,"message":{"role":"assistant","content":[{"type":"text","text":"Found it."}]},"type":"assistant","uuid":"a2"}"#,
        #"{"parentUuid":"a2","isSidechain":false,"type":"user","message":{"role":"user","content":[{"type":"text","text":"Second prompt with an image"},{"type":"image","source":{}}]},"uuid":"u2"}"#,
    ]

    @Test func parsesPromptsAndJoinsReplies() {
        let turns = Transcript.parse(lines: Self.lines)
        #expect(turns.map(\.id) == ["u1", "u2"])
        #expect(turns[0].prompt == #"Read the E.T. app and say "hi""#)
        #expect(turns[0].reply == "Reading now.\n\nFound it.")
        #expect(turns[0].timestamp != nil)
        #expect(turns[1].prompt == "Second prompt with an image")
        #expect(turns[1].reply.isEmpty)
    }

    @Test func keepsToolCallsWithTheirOutput() throws {
        let url = try #require(Bundle.module.url(forResource: "logbook", withExtension: "jsonl", subdirectory: "Fixtures"))
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        let turns = Transcript.parse(lines: lines)
        #expect(turns.map(\.id) == ["p1", "p2"])
        // Text only in the reply, as before (Copilot reads it).
        #expect(turns[0].reply == "Running them.\n\nAll 12 pass.")
        #expect(turns[0].tools.map(\.name) == ["Bash", "Read"])
        #expect(turns[0].tools[0].summary == "swift test")
        #expect(turns[0].tools[0].output == "Test run with 12 tests passed")
        #expect(turns[0].tools[0].isError == false)
        #expect(turns[0].tools[1].summary == "/Users/x/et/Package.swift")
        #expect(turns[0].tools[1].output == "line 1\n[image]")
        #expect(turns[0].tools[1].isError)
        // Still running: no output yet.
        #expect(turns[1].tools.count == 1)
        #expect(turns[1].tools[0].output == nil)
        #expect(turns[1].reply.isEmpty)
    }

    @Test func leadingKeepsRepliesBeforeTheFirstPrompt() throws {
        let url = try #require(Bundle.module.url(forResource: "logbook", withExtension: "jsonl", subdirectory: "Fixtures"))
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        // From the first assistant line: the tail of a file.
        let tail = Array(lines.dropFirst(3))
        #expect(Transcript.parse(lines: tail).map(\.id) == ["p2"])
        let turns = Transcript.parse(lines: tail, leading: true)
        #expect(turns.map(\.id) == [Transcript.leadingTurnID, "p2"])
        #expect(turns[0].prompt.isEmpty)
        #expect(turns[0].reply == "Running them.\n\nAll 12 pass.")
        #expect(turns[0].tools.map(\.name) == ["Bash", "Read"])
        // Starting at a prompt: no leading turn.
        #expect(Transcript.parse(lines: lines, leading: true).map(\.id) == ["p1", "p2"])
    }

    @Test func needleStopsBeforeEscapedCharacters() {
        #expect(Transcript.needle(fromPrompt: "Read the E.T. app and say \"hi\"") == "Read the E.T. app and say ")
        #expect(Transcript.needle(fromPrompt: "ok") == nil)
        #expect(Transcript.needle(fromPrompt: "Let's go with   option\n one mac-mini can handle it, really") == "Let's go with option one mac-mini can ha")
    }

    @Test func renderShortensOldRepliesToFit() {
        let long = String(repeating: "a", count: 5000)
        let turns = [Transcript.Turn(id: "1", prompt: "p1", reply: long), Transcript.Turn(id: "2", prompt: "p2", reply: "short")]
        let text = Transcript.render(turns, budget: 2000)
        #expect(text.count <= 2000)
        #expect(text.contains("[…]"))
        #expect(text.hasSuffix("Claude:\nshort"))
    }

    /// The real script, against a fake HOME with two transcripts.
    @Test func fetchScriptPicksTheTranscriptWithThePrompt() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("et-transcript-\(UUID().uuidString)")
        let project = home.appendingPathComponent(".claude/projects/-Users-x")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let wanted = project.appendingPathComponent("wanted.jsonl")
        try (Self.lines.joined(separator: "\n") + "\n").write(to: wanted, atomically: true, encoding: .utf8)
        // Newer, but without the prompt.
        let other = project.appendingPathComponent("other.jsonl")
        try (Self.lines[1] + "\n").write(to: other, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: other.path)

        func run(_ needle: String?) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", Transcript.fetchScript(needle: needle)]
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }

        let found = try #require(Transcript.decodeFetchOutput(try run("Read the E.T. app and say ")))
        #expect(found.path.hasSuffix("wanted.jsonl"))
        #expect(Transcript.parse(lines: found.lines).map(\.id) == ["u1", "u2"])
        // Without a needle: the newest.
        let newest = try #require(Transcript.decodeFetchOutput(try run(nil)))
        #expect(newest.path.hasSuffix("other.jsonl"))
    }
}

@Suite struct TranscriptPartsTests {
    @Test func textAndToolsKeepTheirOrder() {
        func line(_ type: String, _ uuid: String, _ content: String, stop: String = "null") -> String {
            #"{"type":"\#(type)","uuid":"\#(uuid)","message":{"stop_reason":\#(stop),"content":\#(content)}}"#
        }
        func use(_ id: String) -> String { #"[{"type":"tool_use","id":"\#(id)","name":"Bash","input":{"command":"ls"}}]"# }
        func result(_ id: String) -> String { #"[{"type":"tool_result","tool_use_id":"\#(id)","content":"ok"}]"# }
        var lines = [
            line("user", "p1", #""fix it""#),
            line("assistant", "t1", #"[{"type":"text","text":"Looking."}]"#),
            line("assistant", "a1", use("x")), line("user", "r1", result("x")),
            line("assistant", "a2", use("y")), line("user", "r2", result("y")),
        ]
        let open = Transcript.parse(lines: lines)[0]
        #expect(open.parts == [.text(id: "t1", "Looking."), .tools(0..<2)])
        #expect(!open.ended)
        lines.append(line("assistant", "t2", #"[{"type":"text","text":"Done."}]"#, stop: #""end_turn""#))
        let done = Transcript.parse(lines: lines)[0]
        #expect(done.parts.last == .text(id: "t2", "Done."))
        #expect(done.ended)
        #expect(done.reply == "Looking.\n\nDone.")
        // Stopped with Esc: it does not work any more.
        #expect(Transcript.parse(lines: lines.dropLast() + [line("user", "i", #""[Request interrupted by user]""#)])[0].ended)
    }

    /// Written while the agent worked; a late tool result still finds its call.
    @Test func queuedMessageIsATurn() {
        func queued(_ id: String, _ rest: String) -> String {
            #"{"type":"attachment","uuid":"\#(id)","attachment":{"type":"queued_command","prompt":"\#(id) text"\#(rest)}}"#
        }
        let turns = Transcript.parse(lines: [
            #"{"type":"user","uuid":"p1","message":{"content":"fix it"}}"#,
            #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":"x","name":"Bash","input":{"command":"ls"}}]}}"#,
            queued("note", #","commandMode":"task-notification""#),
            queued("q1", #","commandMode":"prompt","humanTurn":true"#),
            #"{"type":"user","uuid":"r1","message":{"content":[{"type":"tool_result","tool_use_id":"x","content":"ok"}]}}"#,
            #"{"type":"assistant","uuid":"t1","message":{"content":[{"type":"text","text":"Yes."}]}}"#,
        ])
        #expect(turns.map(\.prompt) == ["fix it", "q1 text"])
        #expect(turns[0].tools[0].output == "ok")
        #expect(turns[1].reply == "Yes.")
    }
}
