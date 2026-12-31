import Foundation
import Testing

/// Watch for this (Board #353): etd's own examples (watch.json), and the ops
/// as etd's test reads them.
@Suite struct WatchJSONTests {
    private func replies() throws -> [WatchReply] {
        try JSONDecoder().decode([WatchReply].self, from: Data(EtdJSON.text("watch").utf8))
    }

    @Test func everyReply() throws {
        let replies = try replies()
        #expect(replies.map(\.reply) == ["added", "watches", "error"])
        let added = try #require(replies[0].watch)
        #expect(added.id == 1 && added.session == "build" && added.started == 1_766_649_000 && added.text == "Listening on")
        #expect(added.state == "watching" && added.until == nil && added.at == nil && added.why.isEmpty)
        let watches = try #require(replies[1].watches)
        #expect(watches.map(\.state) == ["watching", "matched", "ended", "expired", "cancelled", "failed"])
        #expect(watches[0].until == 1_766_653_600)
        #expect(watches[1].at == 1_766_650_100 && watches[1].why.hasSuffix("Listening on"))
        #expect(replies[2].error?.contains("another session") == true)
    }

    @Test func ops() throws {
        let add = try JSONSerialization.jsonObject(with: Data(WatchOp.add(session: "build", started: 1_766_650_000, text: "Listening on",
                                                                          until: nil).json.utf8)) as? NSDictionary
        #expect(add == ["op": "add", "session": "build", "started": 1_766_650_000, "text": "Listening on"])
        let timed = try JSONSerialization.jsonObject(with: Data(WatchOp.add(session: "b", started: 1, text: "t", until: 9).json.utf8)) as? NSDictionary
        #expect(timed?["until"] as? Int == 9)
        #expect(WatchOp.list.json == #"{"op":"list"}"#)
        let cancel = try JSONSerialization.jsonObject(with: Data(WatchOp.cancel(3).json.utf8)) as? NSDictionary
        #expect(cancel == ["op": "cancel", "id": 3])
    }
}
