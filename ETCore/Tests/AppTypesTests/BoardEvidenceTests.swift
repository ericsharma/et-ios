import ETCore
import Foundation
import Testing

/// What a delivery says and what etd finds (etd Board #405), as the review
/// shows them (Board #406): from etd's own `changes` example, as a newer
/// etd sends it, as an older one does (the same answer without the new
/// fields), and changed where a case needs it.
@Suite struct BoardEvidenceTests {
    /// The `changes` answer of board.json, as JSON to change.
    private func example() throws -> [String: Any] {
        let replies = try #require(try JSONSerialization.jsonObject(with: Data(EtdJSON.text("board").utf8)) as? [[String: Any]])
        let reply = try #require(replies.first { $0["reply"] as? String == "changes" })
        return try #require(reply["changes"] as? [String: Any])
    }

    private func changes(_ edit: (inout [String: Any]) -> Void = { _ in }) throws -> BoardChanges {
        var changes = try example()
        edit(&changes)
        let data = try JSONSerialization.data(withJSONObject: ["reply": "changes", "changes": changes])
        return try #require(try JSONDecoder().decode(BoardReply.self, from: data).changes)
    }

    private func task(_ id: UInt32) throws -> BoardTask {
        let replies = try JSONDecoder().decode([BoardReply].self, from: Data(EtdJSON.text("board").utf8))
        let tasks = replies.flatMap { ($0.tasks ?? []) + ($0.review ?? []) }
        return try #require(tasks.first { $0.id == id }, "no task #\(id) in board.json")
    }

    /// The example has every word of `state`, each once.
    @Test func everyStateOfTheExample() throws {
        let c = try changes()
        let (needed, extra) = try #require(c.evidence)
        #expect(needed.map(\.name) == ["rust-tests", "rust-clippy", "live-integration", "protocol-contract",
                                       "rust-format", "ios-check", "macos-check", "cargo clippy"])
        #expect(needed.map(\.state) == [.passed, .failed, .notRun, .changed, .otherCommand, .older, .missing, .missing])
        #expect(needed.map(\.kind) == [.required, .required, .required, .required, .required, .required, .required, .usual])
        #expect(extra.map(\.name) == ["rust-tests (focused)"])
        #expect(extra.map(\.kind) == [.extra])
        #expect(needed.filter(\.state.onTip).map(\.name) == ["rust-tests", "rust-clippy"])
        #expect(needed[0].how == "scripts/check.sh rust-tests" && needed[0].files == ["src/a.rs"] && needed[0].more == 2)
        #expect(needed[0].filesLine == "src/a.rs and 2 more")
        #expect(needed[0].run?.cmd == "scripts/check.sh --run rust-tests")
        #expect(c.checksLine == "1 failed · 1 passed · 6 without a result on this commit · 1 other run")
    }

    /// Only a run on this exact commit is a result; an older run, another
    /// command, exit 3 and 4 say why there is none.
    @Test func whatEachStateSays() throws {
        let rows = try #require(try changes().evidence?.needed)
        #expect(rows.map(\.stateLine) == [
            "passed on this commit",
            "failed on this commit, exit 101",
            "did not run on this commit: something it needs was missing",
            "no result: the checkout changed while it ran",
            "no result: only another command ran under this name (true)",
            "no result on this commit; passed on 0a1b2c3",
            "no result: not run on this commit",
            "no result: not run on this commit",
        ])
    }

    /// What the agent says stays its word: a check it says ran is still
    /// missing, with its claim beside it.
    @Test func aClaimIsNoResult() throws {
        let macos = try #require(try changes().evidence?.needed.first { $0.name == "macos-check" })
        #expect(macos.state == .missing && macos.run == nil)
        #expect(macos.said == "passed on mac-mini")
    }

    @Test func theDeliveryInFields() throws {
        let d = try #require(try changes().delivery)
        #expect((d.by, d.at, d.machine) == ("hub/task-7", 1_766_650_000, "hub"))
        #expect(d.source == "3f6c2a9e8d1b4f7a0c5e2d9b8a7f6e5d4c3b2a19")
        #expect(d.base == "0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d")
        #expect(d.depends == [BoardDelivery.Revision(name: "Vendor/etd", revision: "afacc6a1b2c3d4e5f60718293a4b5c6d7e8f9010")])
        #expect(d.summary == "The build is faster.")
        #expect(d.ran == [BoardDelivery.Said(name: "macos-check", text: "passed on mac-mini")])
        #expect(d.skipped.map(\.line) == ["The iPad layout: no simulator there"])
        #expect(d.compatibility == "An older app shows the text.")
        #expect(d.risks == ["The timeout is short."])
        #expect(d.focus == ["src/a.rs: the retry"])
    }

    /// The delivery's pictures (Board #449), and op `shot`'s answer: the
    /// bytes of the one whose hash it names.
    @Test func thePicturesOfTheDelivery() throws {
        let d = try #require(try changes().delivery)
        #expect(d.shots.map(\.name) == ["before.png", "after.png"])
        let (before, after) = (d.shots[0], d.shots[1])
        #expect((before.caption, before.commit, before.kind) == ("iPhone 17 Pro, light", d.base, "png"))
        #expect((before.width, before.height, before.bytes) == (1206, 2622, 48213))
        #expect(after.commit == d.source)
        let replies = try JSONDecoder().decode([BoardReply].self, from: Data(EtdJSON.text("board").utf8))
        let shot = try #require(replies.first { $0.reply == "shot" })
        let bytes = try #require(Data(base64Encoded: shot.data ?? ""))
        #expect(shot.kind == "png")
        #expect(ReviewShots.verified(bytes, hash: after.hash) == bytes)
        #expect(BoardOp.shot(7, hash: after.hash).json.contains(#""op":"shot""#))
        // An etd up to 0.0.52: none.
        let older = try changes { c in
            var delivery = c["delivery"] as? [String: Any] ?? [:]
            delivery["shots"] = nil
            c["delivery"] = delivery
        }
        #expect(older.delivery?.shots == [])
    }

    /// The example was rebased after its delivery, accepted at the commit
    /// delivered, merged, and in a release.
    @Test func eachStageOnItsOwn() throws {
        let rows = try #require(try changes().stageRows)
        #expect(rows.map(\.name) == ["Implemented", "Verified", "Accepted", "Merged", "Released"])
        #expect(rows.map(\.mark) == [.yes, .no, .unknown, .yes, .yes])
        #expect(rows[0].text == "5e6f708 on task-7 on hub, delivered as 3f6c2a9")
        #expect(rows[1].text == "no: a required check failed on this commit")
        #expect(rows[2].text == "you accepted 3f6c2a9, not this commit" && rows[2].at == 1_766_650_050)
        #expect(rows[3].text == "origin's main has it, as hub last fetched (0a1b2c3)")
        #expect(rows[4].text == "in the tag v0.0.53; newest v0.0.54. A tag is not a build that a device runs")
    }

    /// An etd up to 0.0.52 sends none of the new fields: the page shows the
    /// checks and the usual names as before, and no stage.
    @Test func anOlderEtd() throws {
        let c = try changes { c in
            for key in ["results", "delivery", "stages"] { c[key] = nil }
        }
        #expect(c.evidence == nil && c.stageRows == nil && c.delivery == nil)
        #expect(c.checkRows.map(\.name) == ["cargo test", "cargo clippy"])
        #expect(c.checkRows.map(\.state) == [.passed, .unknown])
        #expect(c.checksLine == "1 passed · 1 unknown")
    }

    /// A text delivery stays readable: the task's text is there with or
    /// without the fields.
    @Test func tasksWithAndWithoutFields() throws {
        let review = try task(2)
        #expect(review.status.delivery == "Branch task/7, tests pass.")
        #expect(review.delivery?.summary == "The build is faster.")
        #expect(review.accepted == nil)
        let done = try task(16)
        #expect(done.status.closed && (done.branch ?? "").isEmpty)
        #expect(done.delivery?.source == "3f6c2a9e8d1b4f7a0c5e2d9b8a7f6e5d4c3b2a19")
        #expect(done.accepted == BoardAccepted(at: 1_766_650_050, tip: "3f6c2a9e8d1b4f7a0c5e2d9b8a7f6e5d4c3b2a19"))
        #expect(done.hasChanges)
        let text = try task(14)
        #expect(text.delivery == nil && text.status.delivery == "Branch task/7, tests pass." && !text.hasChanges)
    }

    /// Some required checks ran, the others did not: not verified yet, and
    /// the line says how many lack a result.
    @Test func partialChecks() throws {
        let c = try changes { c in
            var results = c["results"] as? [[String: Any]] ?? []
            results = results.filter { ["rust-tests", "ios-check", "macos-check"].contains($0["name"] as? String) }
            c["results"] = results
            c["stages"] = ["verified": "incomplete", "merged": false, "main_tip": "0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d"] as [String: Any]
        }
        #expect(c.checksLine == "1 passed · 2 without a result on this commit")
        let rows = try #require(c.stageRows)
        #expect(rows[1].mark == .no && rows[1].text == "not yet: a required check has no result on this commit")
        #expect(rows[2].mark == .no && rows[2].text == "not accepted: a done is no Accept")
        #expect(rows[3].mark == .no && rows[3].text == "origin's main does not have this commit, as hub last fetched (0a1b2c3)")
        #expect(rows[4].mark == .unknown && rows[4].text == "no release tag known there")
    }

    /// The branch moved after the delivery: the page is of the new tip, and
    /// a run of the delivered commit is only an older one.
    @Test func aChangedTip() throws {
        let c = try changes()
        #expect(c.moved && c.tip != c.delivered)
        let older = try #require(c.evidence?.needed.first { $0.state == .older })
        #expect(older.run?.commit != c.tip)
        #expect(!older.state.onTip)
        let same = try changes { c in c["delivered"] = c["tip"] }
        #expect(!same.moved)
        #expect(same.stageRows?.first?.text == "5e6f708 on task-7 on hub")
    }

    /// Many runs by hand stay apart from what the change needs.
    @Test func manyDiagnostics() throws {
        let c = try changes { c in
            var results = c["results"] as? [[String: Any]] ?? []
            for n in 1...40 {
                let run: [String: Any] = ["commit": c["tip"] as? String ?? "", "name": "try \(n)", "code": n % 3 == 0 ? 1 : 0, "at": 1_766_650_000 + n]
                results.append(["name": "try \(n)", "class": "extra", "state": n % 3 == 0 ? "failed" : "passed", "run": run])
            }
            c["results"] = results
        }
        let (needed, extra) = try #require(c.evidence)
        #expect(needed.count == 8)
        #expect(extra.count == 41)
        #expect(c.checksLine == "1 failed · 1 passed · 6 without a result on this commit · 41 other runs")
    }

    /// Merged, but in no release tag yet.
    @Test func mergedButNotReleased() throws {
        let c = try changes { c in
            let tip = c["tip"] as? String ?? ""
            c["stages"] = ["verified": "passed", "accepted": ["at": 1_766_650_050, "tip": tip] as [String: Any],
                           "merged": true, "main_tip": tip, "release": "", "last_release": "mac-202612291814"] as [String: Any]
        }
        let rows = try #require(c.stageRows)
        #expect(rows.map(\.mark) == [.yes, .yes, .yes, .yes, .no])
        #expect(rows[2].text == "by you, 5e6f708")
        #expect(rows[3].text == "origin's main has it, as hub last fetched (5e6f708)")
        #expect(rows[4].text == "in no release yet; newest mac-202612291814")
    }

    /// A word of a newer etd shows as unknown, never as passed.
    @Test func wordsOfANewerEtd() throws {
        let c = try changes { c in
            c["results"] = [["name": "fuzz", "class": "nightly", "state": "half_passed"]]
            c["stages"] = ["verified": "mostly"]
        }
        let row = try #require(c.evidence?.needed.first)
        #expect(row.kind == .unknown && row.state == .unknown && row.word == "half_passed")
        #expect(row.stateLine == "unknown: \"half_passed\" is a word of a newer etd")
        #expect(c.checksLine == "1 unknown")
        #expect(c.stageRows?[1].mark == .unknown)
        #expect(c.stageRows?[1].text == "the required checks are not known")
    }

    /// Without rules on the agent's machine, etd says why.
    @Test func nothingRequiredOrNotKnown() throws {
        let none = try changes { c in
            c["results"] = []
            c["stages"] = ["verified": "nothing_required"]
        }
        #expect(none.checksLine == "No check required")
        #expect(none.stageRows?[1].mark == .yes)
        let unknown = try changes { c in
            c["results"] = []
            c["stages"] = ["verified": "unknown", "why": "etd 0.0.52 on hub finds no rules"]
        }
        #expect(unknown.checksLine == "No required check known")
        #expect(unknown.stageRows?[1].text == "the required checks are not known: etd 0.0.52 on hub finds no rules")
    }
}
