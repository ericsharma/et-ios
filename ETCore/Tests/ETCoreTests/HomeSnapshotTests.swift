import Foundation
import Testing
@testable import ETCore

@Suite struct HomeSnapshotTests {
    typealias Item = HomeSnapshot.Item
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func agent(_ name: String, _ kind: Item.Kind, until: TimeInterval? = nil) -> Item {
        Item(id: "trigkey/" + name, kind: kind, title: name, machine: "trigkey", session: name, until: until.map(now.addingTimeInterval))
    }

    func snapshot(_ items: [Item], tasks: Int = 0, after seconds: TimeInterval = 0) -> HomeSnapshot {
        HomeSnapshot(updated: now.addingTimeInterval(seconds), items: items, tasks: tasks)
    }

    @Test func headline() {
        #expect(snapshot([]).headline == "All quiet")
        #expect(snapshot([agent("a", .working)]).headline == "1 working")
        #expect(snapshot([agent("a", .working), agent("b", .done)]).headline == "1 finished")
        #expect(snapshot([agent("a", .asks), agent("b", .done)]).headline == "1 waits for you")
        #expect(snapshot([agent("a", .asks), Item(id: "review/12", kind: .review, title: "App icons")]).headline == "2 wait for you")
    }

    @Test func everythingThatWaitsStaysAndTheRestIsCounted() {
        let many = (1...12).map { agent("a\($0)", .asks) } + (1...20).map { agent("w\($0)", .working) }
        let all = snapshot(many)
        #expect(all.waiting == 12)
        #expect(all.working == 20)
        #expect(all.items.count == 12 + HomeSnapshot.others)
        #expect(all.items.map(\.id) == many.prefix(20).map(\.id))
    }

    @Test func aConfirmRunsOut() {
        let all = snapshot([agent("a", .confirm, until: 600), agent("b", .asks, until: 3600), agent("c", .asks)])
        #expect(all.changes(after: now) == [now.addingTimeInterval(600), now.addingTimeInterval(3600)])
        #expect(all.at(now.addingTimeInterval(599)).waiting == 3)
        #expect(all.at(now.addingTimeInterval(600)).items.map(\.title) == ["b", "c"])
        #expect(all.at(now.addingTimeInterval(9999)).headline == "1 waits for you")
        #expect(all.changes(after: now.addingTimeInterval(600)) == [now.addingTimeInterval(3600)])
    }

    @Test func news() {
        let old = snapshot([agent("a", .asks)], tasks: 1)
        #expect(!snapshot([agent("a", .asks)], tasks: 1, after: 299).isNews(after: old))
        #expect(snapshot([agent("a", .asks)], tasks: 1, after: 300).isNews(after: old))
        #expect(snapshot([agent("a", .asks)], tasks: 2, after: 60).isNews(after: old))
        #expect(snapshot([agent("a", .done)], tasks: 1, after: 60).isNews(after: old))
        // An older connection answers after a newer one.
        #expect(!snapshot([], after: -60).isNews(after: old))
    }

    @Test func taps() {
        let asks = agent("my agent", .asks)
        #expect(asks.url.absoluteString == "et://session?machine=trigkey&session=my%20agent")
        #expect(Item(id: "review/12", kind: .review, title: "App icons").url == AppRoute.boardTask(12).url)
        #expect(Item(id: "confirm/3", kind: .confirm, title: "Confirm a change").url == AppRoute.boardConfirm(3).url)
        #expect(Item(id: "review/x", kind: .review, title: "?").url == HomeSnapshot.board)
        #expect(snapshot([asks, agent("w", .working)]).url == asks.url)
        #expect(snapshot([asks, agent("b", .asks)]).url == HomeSnapshot.home)
        #expect(snapshot([agent("w", .working)]).url == HomeSnapshot.home)
    }

    @Test func survivesTheKeychain() throws {
        let all = snapshot([agent("a", .asks, until: 3600), agent("w", .working)], tasks: 3)
        #expect(try JSONDecoder().decode(HomeSnapshot.self, from: JSONEncoder().encode(all)) == all)
    }
}
