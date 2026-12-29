import Foundation
import Testing
@testable import ETCore

@Suite struct AgentRankTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }

    func agent(_ id: String, _ active: TimeInterval, working: Bool = false, asked: TimeInterval? = nil,
               opened: TimeInterval? = nil, bell: Bool = false) -> AgentFacts {
        AgentFacts(id: id, isAgent: true, working: working, asked: asked.map(ago), active: ago(active),
                   opened: opened.map(ago), bell: bell)
    }

    @Test func groups() {
        func group(_ facts: AgentFacts) -> AgentGroup { AgentRank.group(facts, now: now) }
        #expect(group(agent("a", 60, asked: 58)) == .asks)
        #expect(group(agent("a", 60, working: true)) == .working)
        #expect(group(agent("a", 60)) == .done)
        #expect(group(agent("a", 60, opened: 30)) == .read)
        #expect(group(agent("a", 60, opened: 300)) == .done)
        #expect(group(agent("a", 25 * 3600)) == .quiet)
        #expect(group(agent("a", 25 * 3600, bell: true)) == .done)
        #expect(group(AgentFacts(id: "s", isAgent: false, active: now)) == .quiet)
        #expect(group(AgentFacts(id: "s", isAgent: false, active: now, bell: true)) == .done)
    }

    @Test func answeredAtTheMachine() {
        // The state still says it asks, but it wrote more since.
        #expect(AgentRank.group(agent("a", 10, working: true, asked: 120), now: now) == .working)
        #expect(AgentRank.group(agent("a", 10, asked: 120, opened: 5), now: now) == .read)
    }

    @Test func anErrorIsOnTopUntilItIsOpened() {
        func group(active: TimeInterval, failed: TimeInterval, opened: TimeInterval? = nil, working: Bool = false) -> AgentGroup {
            AgentRank.group(AgentFacts(id: "a", isAgent: true, working: working, failed: ago(failed), active: ago(active),
                                       opened: opened.map(ago)), now: now)
        }
        #expect(group(active: 61, failed: 60) == .asks)
        #expect(group(active: 61, failed: 60, opened: 300) == .asks) // opened before it
        #expect(group(active: 61, failed: 60, opened: 30) == .read)
        #expect(group(active: 10, failed: 60) == .done) // it went on
        #expect(group(active: 61, failed: 60, working: true) == .working)
        #expect(group(active: 25 * 3600, failed: 25 * 3600) == .quiet)
    }

    @Test func lastWordsArriveLate() {
        // Closed just after the reply; the archive had it 2 s later.
        #expect(AgentRank.group(agent("a", 58, opened: 60), now: now) == .read)
        #expect(AgentRank.group(agent("a", 50, opened: 60), now: now) == .done)
    }

    @Test func needFirstThenNewest() {
        var rank = AgentRank()
        let order = rank.order([
            AgentFacts(id: "trigkey/bash", isAgent: false, active: now),
            agent("trigkey/old", 7200),
            agent("trigkey/work", 5, working: true),
            agent("gmktec/new", 600),
            agent("mac/read", 30, opened: 10),
            agent("air/asks", 900, asked: 900),
        ], now: now)
        #expect(order.map(\.id) == ["air/asks", "trigkey/work", "gmktec/new", "trigkey/old", "mac/read", "trigkey/bash"])
        #expect(order.map(\.group) == [.asks, .working, .done, .done, .read, .quiet])
    }

    @Test func workingRowsDoNotJump() {
        var rank = AgentRank()
        _ = rank.order([agent("a", 10, working: true), agent("b", 20, working: true)], now: now)
        // b wrote last now; a stays above it.
        let again = rank.order([agent("a", 10, working: true), agent("b", 1, working: true)], now: now)
        #expect(again.map(\.id) == ["a", "b"])
        // b stopped and began again: it is the newest to start.
        _ = rank.order([agent("a", 10, working: true), agent("b", 1)], now: now)
        let later = rank.order([agent("a", 10, working: true), agent("b", 0, working: true)], now: now)
        #expect(later.map(\.id) == ["b", "a"])
    }

    @Test func swipeStartsAtTheMostUrgent() {
        #expect(AgentRank.ring(["a", "b", "c", "d"], opened: "c") == ["c", "a", "b", "d"])
        #expect(AgentRank.ring(["a", "b"], opened: "new") == ["new", "a", "b"])
    }

    @Test func theOneThatCallsGoesNext() {
        let ring = ["a", "b", "c", "d"]
        let one = AgentRank.callNext("d", in: ring, current: "b", waiting: [])
        #expect(one == ["a", "b", "d", "c"])
        // The next caller goes behind the first.
        #expect(AgentRank.callNext("a", in: one, current: "b", waiting: ["d"]) == ["b", "d", "a", "c"])
        // A quiet one joins.
        #expect(AgentRank.callNext("q", in: ring, current: "b", waiting: []) == ["a", "b", "q", "c", "d"])
        #expect(AgentRank.callNext("b", in: ring, current: "b", waiting: []) == ring)
        #expect(AgentRank.callNext("a", in: ring, current: "gone", waiting: []) == ring)
    }

    @Test func aQuestionAsksForADay() {
        func group(_ facts: AgentFacts) -> AgentGroup { AgentRank.group(facts, now: now) }
        let ask = AgentFacts(id: "a", isAgent: true, question: true, active: now - 60, opened: now)
        #expect(group(ask) == .asks) // also after a look at it
        var working = ask
        working.working = true // a background job runs on
        #expect(group(working) == .asks)
        var old = ask
        old.active = now - 25 * 3600
        #expect(group(old) == .quiet)
    }

    @Test func titles() {
        func title(_ terminal: String, task: String? = nil, _ headline: String? = nil) -> String {
            AgentRank.title(task: task, terminal: terminal, headline: headline, name: "claude", program: "Claude Code")
        }
        #expect(title("✳ Other work", task: "Pin etd") == "Pin etd")
        #expect(title("✳ Login fix") == "Login fix")
        #expect(title("✳ Claude Code", "Find the full disk") == "Find the full disk")
        #expect(title("claude") == "claude")
        #expect(title("") == "claude")
    }

    @Test func projects() {
        #expect(AgentRank.project(repo: "git@github.com:x/et-ios.git", cwd: "/home/e/et-ios") == "et-ios")
        #expect(AgentRank.project(repo: "/home/e/notes", cwd: "/home/e/notes/a") == "notes")
        #expect(AgentRank.project(repo: nil, cwd: "/home/e/work") == "work")
        #expect(AgentRank.project(repo: nil, cwd: "/home/e") == nil)
        #expect(AgentRank.project(repo: nil, cwd: "/Users/e") == nil)
        #expect(AgentRank.project(repo: nil, cwd: "/root") == nil)
        #expect(AgentRank.project(repo: nil, cwd: "") == nil)
    }
}
