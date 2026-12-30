import Foundation
import Testing
@testable import ETCore

@Suite struct LogbookExportTests {
    private var turns: [Transcript.Turn] {
        var first = Transcript.Turn(id: "t1", prompt: "Fix the build", reply: "Fixed.", timestamp: Date(timeIntervalSince1970: 1_766_650_000),
                                    tools: [Transcript.ToolCall(id: "a", name: "Bash", summary: "cargo test", isError: true),
                                            Transcript.ToolCall(id: "b", name: "Read", summary: "")])
        first.ended = true
        let more = Transcript.Turn(id: "t2", prompt: "", reply: "And the docs.")
        return [Transcript.Turn(id: Transcript.leadingTurnID, prompt: "", reply: "before"), first, more]
    }

    private let header = LogbookExport.Header(title: "Build", agent: "Claude", machine: "trigkey", folder: "~/etd",
                                              sessionId: "s-1", partial: true)

    @Test func markdownHasTheTurnsInOrderAndSaysItIsPartial() {
        #expect(LogbookExport.markdown(header, turns: turns) == """
        # Build

        Claude · trigkey · ~/etd · s-1

        _Earlier turns were not loaded, and are not in this file._

        ## You · 2025-12-25T08:06:40Z

        Fix the build

        ## Claude

        Fixed.

        - **Bash**: `cargo test` (failed)
        - **Read**

        ## Claude

        And the docs.

        """)
    }

    @Test func jsonLinesReadBackOneTurnEach() throws {
        let lines = LogbookExport.jsonl(turns).split(separator: "\n")
        #expect(lines.count == 2)
        let first = try #require(try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        #expect(first["id"] as? String == "t1")
        #expect(first["time"] as? String == "2025-12-25T08:06:40Z")
        #expect(first["ended"] as? Bool == true)
        #expect((first["tools"] as? [[String: Any]])?.first?["error"] as? Bool == true)
        let second = try #require(try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any])
        #expect(second["time"] is NSNull)
    }

    @Test func aFileNameHasNoSlash() {
        #expect(LogbookExport.fileName("a/b: c?", ext: "md") == "a b  c.md")
        #expect(LogbookExport.fileName("  ", ext: "jsonl") == "transcript.jsonl")
    }
}

@Suite struct OrderedCapTests {
    @Test func theOldestGoFirst() {
        var cap = OrderedCap(["a", "b", "c"], limit: 3)
        cap.insert("d")
        #expect(cap.items == ["b", "c", "d"])
        #expect(!cap.contains("a"))
    }

    @Test func aKeyAgainIsTheNewest() {
        var cap = OrderedCap(["a", "b", "c"], limit: 3)
        cap.insert("a")
        cap.insert("e")
        #expect(cap.items == ["c", "a", "e"])
    }

    @Test func aStoredListKeepsItsLastPlaces() {
        #expect(OrderedCap(["a", "b", "a", "c"], limit: 2).items == ["a", "c"])
        var cap = OrderedCap([], limit: 500)
        cap.formUnion((0..<600).map(String.init))
        #expect(cap.items.count == 500)
        #expect(cap.items.first == "100")
    }
}

@Suite struct LogbookSyncTests {
    @Test func aFullListDropsWhatRetentionDeleted() {
        // Two sessions open; etd pruned one; the next list from 0 has the other only.
        let open = ["trigkey/a": 1, "trigkey/b": 2]
        #expect(LogbookSync.merged(open, ["trigkey/a": 3], since: 0) == ["trigkey/a": 3])
    }

    @Test func aLaterListOnlyChanges() {
        #expect(LogbookSync.merged(["a": 1, "b": 2], ["b": 5], since: 9) == ["a": 1, "b": 5])
    }

    @Test func anotherArchiveStartsAgain() {
        // A switch resets the cursor to 0: the first list replaces the old archive's.
        #expect(LogbookSync.merged(["old/x": 1], ["new/y": 1], since: 0) == ["new/y": 1])
    }

    @Test func everySixtiethReloadIsFull() {
        #expect(!LogbookSync.isFull(reload: 1))
        #expect(LogbookSync.isFull(reload: 60))
        #expect(LogbookSync.isFull(reload: 120))
    }
}
