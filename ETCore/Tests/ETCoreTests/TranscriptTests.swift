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

    @Test func renderShortensOldRepliesToFit() {
        let long = String(repeating: "a", count: 5000)
        let turns = [Transcript.Turn(id: "1", prompt: "p1", reply: long), Transcript.Turn(id: "2", prompt: "p2", reply: "short")]
        let text = Transcript.render(turns, budget: 2000)
        #expect(text.count <= 2000)
        #expect(text.contains("[…]"))
        #expect(text.hasSuffix("Agent:\nshort"))
    }

    @Test func renderNamesTheAgent() {
        let turns = [Transcript.Turn(id: "1", prompt: "Run the tests", reply: "All 12 pass.")]
        #expect(Transcript.render(turns, budget: 2000, agent: "Grok")
            == "### Exchange 1\nDeveloper:\nRun the tests\n\nGrok:\nAll 12 pass.")
        #expect(!Transcript.render(turns, budget: 2000).contains("Claude"))
    }

    /// The real script, against a fake HOME with two sessions' transcripts.
    @Test func fetchScriptReadsOnlyTheSessionsOwnTranscript() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("et-transcript-\(UUID().uuidString)")
        let project = home.appendingPathComponent(".claude/projects/-Users-x")
        let elsewhere = home.appendingPathComponent(".claude/projects/-Users-x-other")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let wanted = project.appendingPathComponent("1b2c3d4e-0000-4000-8000-000000000001.jsonl")
        try (Self.lines.joined(separator: "\n") + "\n").write(to: wanted, atomically: true, encoding: .utf8)
        // Another project's session: newer, and the last prompt is too
        // short to tell them apart.
        let other = elsewhere.appendingPathComponent("9f8e7d6c-0000-4000-8000-000000000002.jsonl")
        try (Self.lines[1] + "\n").write(to: other, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: other.path)

        func run(_ sessionId: String) throws -> (output: String, status: Int32) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", try #require(Transcript.fetchScript(sessionId: sessionId))]
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (String(decoding: data, as: UTF8.self), process.terminationStatus)
        }

        let found = try #require(Transcript.decodeFetchOutput(try run("1b2c3d4e-0000-4000-8000-000000000001").output))
        #expect(found.path == wanted.path)
        #expect(Transcript.parse(lines: found.lines).map(\.id) == ["u1", "u2"])
        // A session with no file there: an error, not the newest file.
        let missing = try run("5a5a5a5a-0000-4000-8000-000000000003")
        #expect(missing.status == 3)
        #expect(missing.output.contains("ET_NO_TRANSCRIPT"))
        #expect(Transcript.decodeFetchOutput(missing.output) == nil)
    }

    @Test func fetchScriptTakesOnlyASessionId() {
        #expect(Transcript.fetchScript(sessionId: "1b2c3d4e-0000-4000-8000-000000000001") != nil)
        for bad in ["", "*", "../x", "a b", "x;rm", "$(id)", "a/b"] {
            #expect(Transcript.fetchScript(sessionId: bad) == nil, "\(bad)")
        }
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

    /// A call right after a finished one only makes the last tools part
    /// longer: the Read view must still draw it (Board #190).
    @Test func versionChangesWhenAToolStarts() {
        func line(_ type: String, _ content: String) -> String {
            #"{"type":"\#(type)","uuid":"\#(UUID().uuidString)","message":{"content":\#(content)}}"#
        }
        func use(_ id: String) -> String { line("assistant", #"[{"type":"tool_use","id":"\#(id)","name":"Bash","input":{"command":"ls"}}]"#) }
        func result(_ id: String) -> String { line("user", #"[{"type":"tool_result","tool_use_id":"\#(id)","content":"ok"}]"#) }
        var lines = [line("user", #""build it""#), use("x"), result("x")]
        let before = Transcript.version(of: Transcript.parse(lines: lines))
        lines.append(use("y"))
        let running = Transcript.parse(lines: lines)
        #expect(running[0].parts == [.tools(0..<2)])
        #expect(Transcript.version(of: running) != before)
        lines.append(result("y"))
        #expect(Transcript.version(of: Transcript.parse(lines: lines)) != Transcript.version(of: running))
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

/// Where a followed transcript starts (Board #193).
struct TranscriptStartTests {
    @Test func wholeLinesEndAtTheOffset() {
        #expect(Transcript.start(of: ["{}", "{\"a\":1}"], end: 111) == 100)
    }

    /// The file starts with one bad byte: 1 byte on disk, 3 once decoded.
    @Test func aBrokenByteAtTheStartIsNoCrash() {
        let decoded = String(decoding: [0xFF] + Array("{}".utf8), as: UTF8.self)
        #expect(decoded.utf8.count == 5)
        #expect(Transcript.start(of: [decoded], end: 4) == 0)
    }
}
