import Foundation
import Testing

/// etd's `changes` reply (docs/PLAN-review.md §3.3) and what the changes
/// page makes of its checks.
@Suite struct BoardChangesTests {
    static let json = """
        {"reply":"changes","changes":{
          "id":7,"machine":"hub","project":"etd","branch":"task-7","main":"main",
          "fork":"f000000000","from":"r000000000","tip":"t000000000",
          "delivered":"d000000000","reviewed":"r000000000","since_why":"",
          "commits":[{"id":"t000000000","at":1766650100,"subject":"fix: the review"}],
          "files":[{"path":"src/a.rs","from":"src/old.rs","added":3,"removed":1},{"path":"logo.png","added":null,"removed":null}],
          "diff":"diff --git a/src/a.rs b/src/a.rs\\n","cut":true,
          "checks":[
            {"commit":"t000000000","name":"cargo test","code":0,"at":1766650100,"secs":42,"by":"hub/task-7","tail":"ok"},
            {"commit":"t000000000","name":"cargo clippy","code":1,"at":1766650090,"secs":9.5,"by":"hub/task-7","tail":"1 warning"},
            {"commit":"t000000000","name":"cargo clippy","code":0,"at":1766650095},
            {"commit":"r000000000","name":"cargo fmt --check","code":0,"at":1766650000}
          ],
          "usual":["cargo test","nix build"]
        }}
        """

    private func changes(_ text: String = json) throws -> BoardChanges {
        try #require(try JSONDecoder().decode(BoardReply.self, from: Data(text.utf8)).changes)
    }

    @Test func decodesEveryField() throws {
        let c = try changes()
        #expect((c.id, c.machine, c.project, c.branch, c.main) == (7, "hub", "etd", "task-7", "main"))
        #expect((c.fork, c.from, c.tip, c.delivered, c.reviewed, c.sinceWhy) == ("f000000000", "r000000000", "t000000000", "d000000000", "r000000000", ""))
        #expect(c.commits == [BoardChanges.Commit(id: "t000000000", at: 1_766_650_100, subject: "fix: the review")])
        #expect(c.files == [BoardChanges.File(path: "src/a.rs", from: "src/old.rs", added: 3, removed: 1),
                            BoardChanges.File(path: "logo.png", from: nil, added: nil, removed: nil)])
        #expect(c.diff == "diff --git a/src/a.rs b/src/a.rs\n")
        #expect(c.cut)
        #expect(c.checks.count == 4)
        #expect(c.checks[1].secs == 9.5)
        #expect(c.usual == ["cargo test", "nix build"])
        #expect(c.moved)
        #expect(c.sizeLine == "2 files · +3 −1")
    }

    /// The fields an older etd or a smaller answer leaves out have defaults.
    @Test func onlyTheTipIsNeeded() throws {
        let c = try changes(#"{"reply":"changes","changes":{"id":3,"tip":"abc","fork":"f"}}"#)
        #expect(c.from == "f")
        #expect(c.files.isEmpty && c.checks.isEmpty && c.usual.isEmpty && !c.cut)
        #expect(!c.moved)
        #expect(c.checksLine == "No checks recorded")
    }

    /// What main usually has comes first, then the branch's others; the last
    /// run on the tip counts, an older commit's run leaves it unknown.
    @Test func checksOnTheTip() throws {
        let rows = try changes().checkRows
        #expect(rows.map(\.name) == ["cargo test", "nix build", "cargo clippy", "cargo fmt --check"])
        #expect(rows.map(\.state) == [.passed, .unknown, .passed, .unknown])
        #expect(rows[2].run?.at == 1_766_650_095)
        #expect(rows[1].older == nil)
        #expect(rows[3].older?.commit == "r000000000")
        #expect(try changes().checksLine == "2 passed · 2 unknown")
    }

    @Test func aFailedCheckComesFirstInTheLine() throws {
        let failed = Self.json.replacingOccurrences(of: #""code":0,"at":1766650095"#, with: #""code":2,"at":1766650095"#)
        #expect(try changes(failed).checksLine == "1 failed · 1 passed · 2 unknown")
    }

    @Test func opsCarryTheTip() throws {
        func change(_ op: BoardOp) throws -> [String: Any] {
            let ask = try JSONSerialization.jsonObject(with: Data(op.json.utf8)) as? [String: Any]
            return try #require((ask?["op"] as? [String: Any])?["change"] as? [String: Any])
        }
        #expect(try change(.change(7, .accept(tip: "abc")))["tip"] as? String == "abc")
        #expect(try change(.change(7, .accept(tip: nil)))["tip"] == nil)
        #expect(try change(.change(7, .accept(tip: "")))["tip"] == nil)
        let revise = try change(.change(7, .revise("Use one query.", tip: "abc")))
        #expect(revise["do"] as? String == "revise" && revise["text"] as? String == "Use one query." && revise["tip"] as? String == "abc")
        let ask = try JSONSerialization.jsonObject(with: Data(BoardOp.changes(7, since: nil).json.utf8)) as? [String: Any]
        let op = try #require(ask?["op"] as? [String: Any])
        #expect(op["op"] as? String == "changes" && op["id"] as? Int == 7 && op["since"] as? String == "")
    }
}
