import ETCore
import Foundation

// "Since you left" (Board #351): what ETCore's `CatchUp` takes of the
// Board's JSON. AppTypesTests read etd's own examples with it.

extension BoardTask {
    /// The facts of this task that the catch-up looks at.
    var catchUp: CatchUp.TaskFacts {
        // A note by `you` from a shell is no word of the owner's (Board #236).
        let note = notes?.last.map { (by: ($0.shell ?? "").isEmpty ? $0.by : "shell", at: $0.at, text: $0.text) }
        let asks = !(choices ?? []).isEmpty || !(questions ?? []).isEmpty
        let question = questions?.first.map { first in
            (questions?.count ?? 0) > 1 ? "\(first.text) (and \((questions?.count ?? 1) - 1) more)" : first.text
        } ?? BoardQuestion.text(body ?? "", choices: choices ?? [])
        // A delivery of an etd up to 0.0.52 has only the status's words.
        let review = status.state == "review" ? status.at : nil
        let summary = delivery.map(\.summary).flatMap { $0.isEmpty ? nil : $0 } ?? status.delivery ?? ""
        return CatchUp.TaskFacts(
            id: id, title: title, project: project ?? "", forYou: forWho == "you", state: status.state, stateAt: status.at,
            created: created, asks: asks, question: question, later: waitsUntil != nil, deliveredAt: delivery?.at ?? review,
            summary: summary, hasChanges: hasChanges, acceptedAt: accepted?.at, lastNote: note)
    }
}

extension BoardChanges {
    /// The checks that the change needs and that failed on the delivered
    /// commit, as the review shows them; an older etd's: those of its checks
    /// whose last run there failed. Focused and other runs do not count.
    var failedChecks: [String] {
        if let (needed, _) = evidence { return needed.filter { $0.state == .failed }.map(\.name) }
        return checkRows.filter { $0.state == .failed }.map(\.name)
    }
}
