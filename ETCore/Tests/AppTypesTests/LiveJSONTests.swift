import ETCore
import Foundation
import Testing

/// ETCore's live types read etd's own examples (live.json and agents.json, etd 4e5f61d), as
/// et-link's types do: the tests of plans/011 and 012 run on what etd sends.
@Suite struct LiveJSONTests {
    @Test func snapshotOfTheFixture() throws {
        let json = try EtdJSON.text("live")
        let all = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        let first = try #require(all.first { $0["reply"] as? String == "snapshot" }?["snapshot"])
        let snapshot = try JSONDecoder().decode(Live.Snapshot.self, from: JSONSerialization.data(withJSONObject: first))
        #expect(snapshot.machine == "trigkey")
        #expect(snapshot.session.mmSession == "fix-login")
        // Busy, with a question: waiting, as et-proto's `View::state` says.
        #expect(snapshot.session.state == "waiting")
        #expect(snapshot.working)
        #expect(snapshot.offer == .busy(steer: true, queue: true))
        #expect(snapshot.stops)
        #expect(snapshot.stopNote.contains("queue"))
        #expect(snapshot.contextLabel == "52k of 200k tokens (26%)")
        #expect(snapshot.running.map(\.title) == ["cargo test"])
        #expect(snapshot.questions.first?.choices == ["main", "next"])
        #expect(snapshot.questions.first?.asker == "The model asks you")
        #expect(snapshot.commands.first.map(LiveOutbox.status) == .submitted)
        #expect(snapshot.liveReply(entries: [], lastReply: nil)?.text == "The tests pass. ")
        // etd 007 (plans/012): the parts of a managed session's view.
        #expect(snapshot.session.managed == nil)
        #expect(snapshot.failed == "529 overloaded")
        #expect(snapshot.source == Live.Source(sessionId: "01a2b58a-3c7f-76da-a73d-043ee4c1e37e", entry: "b1c2d3e4", leaf: "c2d3e4f5"))
        #expect(snapshot.thinking == "medium")
        #expect(snapshot.levels == ["off", "medium", "high"])
        #expect(snapshot.models.map(\.provider) == ["anthropic"])
        #expect(snapshot.currentModel?.name == "Claude Opus 5.6")
        #expect(snapshot.forks == [Live.ForkPoint(entry: "b1c2d3e4", text: "Fix the login")])
        #expect(snapshot.totalLabel == "90k in · 4k out · 70k read from cache · 8k written to cache")
        #expect(snapshot.notice?.level == "info")
        #expect(snapshot.questions.first?.input == nil)
    }

    /// A start's answer: a session without a terminal.
    @Test func startedOfTheFixture() throws {
        let json = try EtdJSON.text("live")
        let all = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        let started = try #require(all.first { $0["reply"] as? String == "started" }?["session"])
        let session = try JSONDecoder().decode(Live.Session.self, from: JSONSerialization.data(withJSONObject: started))
        #expect(session.mmSession.isEmpty)
        #expect(session.managed == "managed/0a1b2c3d")
        #expect(session.name == "managed/0a1b2c3d")
        #expect(Live.isManaged(session.name))
        #expect(session.can(.setModel) && session.can(.fork) && session.can(.close) && session.can(.answerText))
    }

    /// `Agents`' `live.managed`: those that ran, and why none starts.
    @Test func managedOfTheAgentsFixture() throws {
        let json = try EtdJSON.text("agents")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let live = try #require(root["live"] as? [String: Any])
        let managed = try JSONDecoder().decode(Live.Managed.self, from: JSONSerialization.data(withJSONObject: try #require(live["managed"])))
        #expect(!managed.ready)
        #expect(managed.whyNot(on: "trigkey")?.contains("etd agents managed on") == true)
        let crashed = try #require(managed.sessions.first)
        #expect(crashed.state == "crashed" && crashed.resumable && crashed.instance == nil)
        #expect(crashed.source?.sessionId == "01a2b58a-3c7f-76da-a73d-043ee4c1e37e")
        #expect(crashed.endedNote?.contains("Nothing runs again by itself") == true)
        let sessions = try #require(live["sessions"] as? [Any])
        let terminal = try JSONDecoder().decode([Live.Session].self, from: JSONSerialization.data(withJSONObject: sessions))
        #expect(terminal.first?.managed == nil && terminal.first?.name == "fix-login")
    }
}
