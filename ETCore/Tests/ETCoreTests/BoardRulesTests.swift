import Foundation
import Testing
@testable import ETCore

@Suite struct BoardRulesTests {
    @Test func aSwipeMarksDoneOnlyATaskWithNobodyOnIt() {
        for state in ["open", "waiting", "blocked"] {
            #expect(BoardRules.canSwipeDone(state: state, parentWaits: false), "\(state)")
        }
        for state in ["starting", "doing", "review", "done", "dropped"] {
            #expect(!BoardRules.canSwipeDone(state: state, parentWaits: false), "\(state)")
        }
        // A child's answer is its parent's.
        #expect(!BoardRules.canSwipeDone(state: "open", parentWaits: true))
    }

    @Test func acceptAndReviseAreForTheOwnersDeliveries() {
        #expect(BoardRules.canReview(state: "review", parentWaits: false))
        #expect(!BoardRules.canReview(state: "review", parentWaits: true))
        #expect(!BoardRules.canReview(state: "doing", parentWaits: false))
    }

    @Test func autopilotTakesOnlyTasksForAnyone() {
        #expect(BoardRules.autopilotMayStart(forWho: "anyone"))
        #expect(!BoardRules.autopilotMayStart(forWho: "you"))
        #expect(!BoardRules.autopilotMayStart(forWho: "hub/task-7"))
    }
}

@Suite struct BoardSearchTests {
    private let texts: [String?] = ["Fix the büild", "It fails on **main**.", "etd", "anyone", "doing", "hub/task-7", nil]

    @Test func everyWordMustBeSomewhere() {
        #expect(BoardSearch.matches("", id: 7, texts: texts))
        #expect(BoardSearch.matches("BUILD main", id: 7, texts: texts))
        #expect(BoardSearch.matches("task-7 etd", id: 7, texts: texts))
        #expect(!BoardSearch.matches("build windows", id: 7, texts: texts))
    }

    @Test func aNumberIsThatTask() {
        #expect(BoardSearch.matches("#7", id: 7, texts: texts))
        #expect(!BoardSearch.matches("#70", id: 7, texts: texts))
        #expect(BoardSearch.matches("#7 fix", id: 7, texts: texts))
        // "#" alone is a word like any other.
        #expect(!BoardSearch.matches("#", id: 7, texts: texts))
    }
}

@Suite struct BudgetMeterTests {
    private let started: UInt64 = 1_766_650_005

    @Test func gaugesOfTheirLimits() {
        let meter = BudgetMeter(calls: 12, limitCalls: 400, limitSecs: 10_800, started: started,
                                now: Date(timeIntervalSince1970: TimeInterval(started) + 3_900))
        #expect(meter.callsFraction == 0.03)
        #expect(meter.timeFraction.map { ($0 * 1000).rounded() } == 361)
        #expect(meter.callsText == "12 of 400 tool calls")
        #expect(meter.timeText == "1 h 5 min of 3 h")
        #expect(!meter.unlimited)
    }

    @Test func aChildAgentHasNoLimit() {
        let meter = BudgetMeter(calls: 1, limitCalls: 0, limitSecs: 0, started: started,
                                now: Date(timeIntervalSince1970: TimeInterval(started) + 45))
        #expect(meter.unlimited)
        #expect(meter.callsFraction == nil)
        #expect(meter.timeFraction == nil)
        #expect(meter.callsText == "1 tool call")
        #expect(meter.timeText == "45 s")
    }

    @Test func aClockBehindTheMachinesIsNoTime() {
        let meter = BudgetMeter(calls: 0, limitCalls: 400, limitSecs: 60, started: started,
                                now: Date(timeIntervalSince1970: TimeInterval(started) - 100))
        #expect(meter.elapsed == 0)
        #expect(meter.timeText == "0 s of 1 min")
    }
}
