import ETCore
import Foundation

extension AgentFeed {
    /// The top of the list, as Home shows it. Nothing before the first news.
    func publish(leaving: Bool = false) {
        guard let news else { return }
        func item(_ row: Row, _ kind: HomeSnapshot.Item.Kind, text: String?, until: Date? = nil) -> HomeSnapshot.Item {
            .init(id: row.id, kind: kind, title: row.displayTitle, text: text, place: row.place, machine: row.machine,
                  session: row.name, until: until)
        }
        // Unanswered, a change is gone after 10 minutes, a question after a day.
        let confirms = confirms.map {
            HomeSnapshot.Item(id: "confirm/\($0.id)", kind: .confirm, title: "Confirm a change", text: $0.what,
                              until: Date(timeIntervalSince1970: Double($0.asked) + 600))
        }
        let asks = rows(in: .asks).map {
            item($0, .asks, text: $0.wantsInWidget, until: $0.ask == nil ? nil : $0.active.addingTimeInterval(AgentRank.quietAfter))
        }
        let review = review.map {
            HomeSnapshot.Item(id: "review/\($0.id)", kind: .review, title: $0.title, text: $0.status.delivery, place: $0.project)
        }
        HomeSnapshot(
            updated: news,
            items: confirms + asks + review + rows(in: .working).map { item($0, .working, text: nil) }
                + rows(in: .done).map { item($0, .done, text: $0.said) },
            tasks: tasksForYou
        ).publish(leaving: leaving)
    }
}
