import ETCore
import Foundation
import Testing

/// ETCore's live types read etd's own example (live.json, etd 880204c), as
/// et-link's types do: the tests of plans/011 run on what etd sends.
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
    }
}
