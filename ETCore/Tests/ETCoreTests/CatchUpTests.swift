import Foundation
import Testing
@testable import ETCore

struct CatchUpTests {
    private let now: UInt64 = 1_766_650_000

    private func task(_ id: UInt32, project: String = "et-ios", state: String = "open", stateAt: UInt64? = nil, forYou: Bool = false,
                      asks: Bool = false, later: Bool = false, delivered: UInt64? = nil, hasChanges: Bool = false,
                      accepted: UInt64? = nil, note: (String, UInt64, String)? = nil) -> CatchUp.TaskFacts {
        CatchUp.TaskFacts(id: id, title: "Task \(id)", project: project, forYou: forYou, state: state, stateAt: stateAt,
                          created: now - 10 * 86400, asks: asks, question: "Which one?\nMore text", later: later,
                          deliveredAt: delivered, summary: "Faster builds.", hasChanges: hasChanges, acceptedAt: accepted,
                          lastNote: note.map { (by: $0.0, at: $0.1, text: $0.2) })
    }

    @Test func eachKindFromATask() {
        let question = CatchUp.items(task(1, forYou: true, asks: true))
        #expect(question.map(\.id) == ["question:1"])
        #expect(question[0].detail == "Which one?")
        #expect(question[0].route == .boardTask(1))
        // Answered, waiting for a date, or delivered: no question.
        #expect(CatchUp.items(task(1, state: "done", stateAt: now, forYou: true, asks: true, note: ("you", now, "Yes"))).map(\.id)
            == ["answered:1:\(now)"])
        #expect(CatchUp.items(task(1, state: "blocked", forYou: true, asks: true, later: true)).isEmpty)

        let delivered = CatchUp.items(task(2, state: "review", stateAt: now, delivered: now - 5, hasChanges: true))
        #expect(delivered.map(\.id) == ["delivered:2:\(now - 5)"])
        #expect(delivered[0].route == .boardChanges(2) && delivered[0].checkable)
        let accepted = CatchUp.items(task(2, state: "done", stateAt: now, delivered: now - 5, accepted: now))
        #expect(accepted.map(\.kind) == [.delivered, .decision])
        #expect(accepted[1].detail == "Accepted")
        // An agent's done without a delivery's fields: its note.
        let done = CatchUp.items(task(3, state: "done", stateAt: now, note: ("hub/task-3", now, "c12c895 on main.\nMore.")))
        #expect(done.map(\.id) == ["delivered:3:\(now)"] && done[0].detail == "c12c895 on main.")
        #expect(CatchUp.items(task(4, state: "dropped", stateAt: now, note: ("you", now, "Not needed"))).map(\.detail) == ["Dropped: Not needed"])
        // An agent drops its own: no decision of the owner's.
        #expect(CatchUp.items(task(4, state: "dropped", stateAt: now, note: ("hub/task-4", now, "Duplicate"))).isEmpty)
    }

    @Test func questionsStayUntilAnsweredWhateverWasRead() {
        let items = CatchUp.items(task(1, forYou: true, asks: true)) + CatchUp.items(task(2, state: "review", stateAt: now, delivered: now - 100))
        let read = ["et-ios": now]
        let groups = CatchUp.groups(items, read: read, now: now)
        #expect(groups.map { $0.items.map(\.id) } == [["question:1"]])
        #expect(groups[0].readUpTo == nil) // only a question: Read moves nothing
        #expect(groups[0].news == 0)
    }

    @Test func newsAfterTheReadPositionOnly() {
        let items = [100, 200, 300].flatMap { ago in
            CatchUp.items(task(UInt32(ago), state: "review", stateAt: now - UInt64(ago), delivered: now - UInt64(ago)))
        }
        let groups = CatchUp.groups(items, read: ["et-ios": now - 250], now: now)
        #expect(groups.map { $0.items.map(\.id) } == [["delivered:100:\(now - 100)", "delivered:200:\(now - 200)"]])
        #expect(groups[0].readUpTo == now - 100)
        #expect(groups[0].since == now - 250)
        // Read up to it: nothing new, also on the device that comes back.
        #expect(CatchUp.groups(items, read: ["et-ios": now - 100], now: now).isEmpty)
    }

    @Test func noPositionIsTheLastThreeDaysAndNeverOlderThanTwoWeeks() {
        let old = CatchUp.items(task(1, state: "done", stateAt: now - 4 * 86400, delivered: now - 4 * 86400))
        let recent = CatchUp.items(task(2, state: "done", stateAt: now - 86400, delivered: now - 86400))
        #expect(CatchUp.groups(old + recent, read: [:], now: now).flatMap(\.items).map(\.id) == ["delivered:2:\(now - 86400)"])
        #expect(CatchUp.groups(old, read: ["et-ios": now - 30 * 86400], now: now).flatMap(\.items).map(\.id) == ["delivered:1:\(now - 4 * 86400)"])
        let ancient = CatchUp.items(task(3, state: "done", stateAt: now - 20 * 86400, delivered: now - 20 * 86400))
        #expect(CatchUp.groups(ancient, read: ["et-ios": now - 30 * 86400], now: now).isEmpty)
    }

    @Test func orderQuestionFirstThenFailedDecidedDelivered() {
        let delivered = CatchUp.items(task(2, state: "review", stateAt: now - 50, delivered: now - 50, hasChanges: true))[0]
        let failed = CatchUp.failed(delivered, checks: ["swift-tests"])!
        #expect(failed.id == "failed:2:\(now - 50)" && failed.detail == "Failed: swift-tests" && failed.route == .boardChanges(2))
        let ask = CatchUp.ask(machine: "hub", session: "claude", id: "m1", text: "Push it?", title: "claude", project: "et-ios", at: now - 5)
        var items: [CatchUp.Item] = CatchUp.items(task(3, state: "done", stateAt: now - 10, delivered: now - 20, accepted: now - 10))
        items += [delivered, failed]
        items += CatchUp.items(task(1, forYou: true, asks: true))
        items.append(ask)
        let ids = CatchUp.groups(items, read: [:], now: now).flatMap(\.items).map(\.id)
        #expect(ids == ["question:1", "ask:m1", "failed:2:\(now - 50)", "accepted:3:\(now - 10)", "delivered:3:\(now - 20)",
                        "delivered:2:\(now - 50)"])
        #expect(CatchUp.failed(delivered, checks: []) == nil)
    }

    @Test func projectsWithAQuestionFirstThenTheNewest() {
        let items = CatchUp.items(task(1, project: "etd", state: "done", stateAt: now - 10, delivered: now - 10))
            + CatchUp.items(task(2, project: "nixos-config", state: "done", stateAt: now - 20, delivered: now - 20))
            + CatchUp.items(task(3, project: "", forYou: true, asks: true))
        #expect(CatchUp.groups(items, read: [:], now: now).map(\.project) == ["", "etd", "nixos-config"])
    }

    @Test func theSameItemOnceAndAtMostTwelve() {
        let one = CatchUp.items(task(1, state: "done", stateAt: now - 10, delivered: now - 10))
        #expect(CatchUp.groups(one + one, read: [:], now: now).flatMap(\.items).count == 1)
        let many = (1...20).flatMap { CatchUp.items(task(UInt32($0), state: "done", stateAt: now - UInt64($0), delivered: now - UInt64($0))) }
        let group = CatchUp.groups(many, read: [:], now: now)[0]
        #expect(group.items.count == CatchUp.most && group.more == 8 && group.news == 20)
        // Read takes the hidden ones too.
        #expect(group.readUpTo == now - 1)
    }

    @Test func checksOfTheNewestDeliveries() {
        let items = (1...10).flatMap { (i: Int) -> [CatchUp.Item] in
            let at = now - UInt64(i)
            return CatchUp.items(task(UInt32(i), state: "review", stateAt: at, delivered: at, hasChanges: i != 1))
        }
        let asked = CatchUp.checksToAsk(CatchUp.groups(items, read: [:], now: now), most: 3)
        #expect(asked.map(\.id) == ["delivered:2:\(now - 2)", "delivered:3:\(now - 3)", "delivered:4:\(now - 4)"])
    }

    @Test func briefingSaysTheQuestionsFirst() {
        let items = CatchUp.items(task(7, project: "etd", state: "done", stateAt: now - 10, delivered: now - 10))
            + CatchUp.items(task(1, forYou: true, asks: true))
        let text = CatchUp.briefing(CatchUp.groups(items, read: [:], now: now))
        #expect(text == "Since you left. One question waits: 1, Task 1. etd. Delivered: 7, Task 7.")
        #expect(CatchUp.briefing([]) == "Nothing new since you left.")
    }
}

struct ReadPositionsTests {
    @Test func theNewestOfAnyDeviceCounts() {
        var read = ReadPositions(["et-ios": 100, "etd": 300])
        read.take(["et-ios": 200, "etd": 250, "": 50])
        #expect(read.positions == ["et-ios": 200, "etd": 300, "": 50])
        #expect(read.shared)
        #expect(read.due() == ["etd": 300]) // this device's is newer
        read.mark("etd", upTo: 100) // older: nothing moves back
        #expect(read["etd"] == 300)
    }

    @Test func eachPositionIsSentOnceAndAFailedSendStays() {
        var read = ReadPositions()
        read.mark("et-ios", upTo: 100)
        #expect(read.due().isEmpty) // the Board has not answered, or is older
        #expect(!read.shared)
        read.take([:])
        let due = read.due()
        #expect(due == ["et-ios": 100])
        // The send failed: still due at the next refresh, and still read here.
        read.take([:])
        #expect(read.due() == due && read["et-ios"] == 100)
        read.sent(due)
        #expect(read.due().isEmpty)
        read.mark("et-ios", upTo: 150)
        #expect(read.due() == ["et-ios": 150])
        // An older etd: kept here only.
        read.take(nil)
        #expect(read.due().isEmpty && !read.shared && read["et-ios"] == 150)
    }

    /// Start on the Mac, go on on the phone, back to the Mac: nothing is read
    /// twice, and the question stays until it is answered. The Board keeps
    /// the newest position of any device, as etd's op `read` does.
    @Test func macThenPhoneThenMacReadsNothingTwice() {
        let now: UInt64 = 1_766_650_000
        var board: [String: UInt64] = [:]
        func send(_ read: inout ReadPositions) {
            let due = read.due()
            board.merge(due) { max($0, $1) }
            read.sent(due)
        }
        func delivered(_ id: UInt32, _ at: UInt64) -> [CatchUp.Item] {
            CatchUp.items(CatchUp.TaskFacts(id: id, title: "T\(id)", project: "et-ios", forYou: false, state: "review", stateAt: at,
                                            created: at, asks: false, question: "", later: false, deliveredAt: at, summary: "",
                                            hasChanges: false, acceptedAt: nil, lastNote: nil))
        }
        let question = CatchUp.items(CatchUp.TaskFacts(id: 9, title: "Q", project: "et-ios", forYou: true, state: "open", stateAt: nil,
                                                       created: now - 500, asks: true, question: "Which?", later: false, deliveredAt: nil,
                                                       summary: "", hasChanges: false, acceptedAt: nil, lastNote: nil))
        var items = question + delivered(1, now - 300) + delivered(2, now - 200)
        var mac = ReadPositions(), phone = ReadPositions()

        mac.take(board)
        let first = CatchUp.groups(items, read: mac.positions, now: now)
        #expect(first[0].items.map(\.id) == ["question:9", "delivered:2:\(now - 200)", "delivered:1:\(now - 300)"])
        mac.mark("et-ios", upTo: first[0].readUpTo!)
        send(&mac)

        // On the phone: only the question, and what came after.
        items += delivered(3, now - 100)
        phone.take(board)
        let second = CatchUp.groups(items, read: phone.positions, now: now)
        #expect(second[0].items.map(\.id) == ["question:9", "delivered:3:\(now - 100)"])
        phone.mark("et-ios", upTo: second[0].readUpTo!)
        // The first send fails: the phone has it read, and sends it later.
        phone.take(board)
        #expect(CatchUp.groups(items, read: phone.positions, now: now)[0].items.map(\.id) == ["question:9"])
        send(&phone)

        // Back on the Mac, which still had the older position.
        mac.take(board)
        #expect(CatchUp.groups(items, read: mac.positions, now: now)[0].items.map(\.id) == ["question:9"])
        // Answered: nothing at all.
        items.removeAll { $0.id == "question:9" }
        #expect(CatchUp.groups(items, read: mac.positions, now: now).isEmpty)
    }

    @Test func atMostAHundredAtOnce() {
        var read = ReadPositions()
        for i in 0..<150 { read.mark("p\(i)", upTo: UInt64(i + 1)) }
        read.take([:])
        let due = read.due()
        #expect(due.count == ReadPositions.most && due["p149"] == 150 && due["p0"] == nil)
    }
}
