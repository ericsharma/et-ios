import Foundation
import Testing
@testable import ETCore

/// Board #455: several questions on one card.
@Suite struct BoardQuestionsTests {
    let questions = [(text: "Which date format?", choices: ["ISO (Recommended)", "Locale"]), (text: "Where do logs go?", choices: ["stdout", "a file"])]

    @Test func theTextWithoutTheLinesForAnOlderApp() {
        let body = "For the logs.\n\nQuestions:\n1. Which date format?\n   - ISO (Recommended)\n   - Locale\n2. Where do logs go?\n   - stdout\n   - a file"
        #expect(BoardQuestion.text(body, questions: questions) == "For the logs.")
        #expect(BoardQuestion.text(String(body.drop(while: { $0 != "Q" })), questions: questions) == "")
        // Changed by hand: kept as it is.
        #expect(BoardQuestion.text(body + " (edited)", questions: questions) == body + " (edited)")
        #expect(BoardQuestion.text("Plain.", questions: []) == "Plain.")
    }

    /// Send only once each question has a choice: never one for the owner.
    @Test func oneAnswerForAll() {
        let texts = questions.map(\.text)
        #expect(BoardQuestion.answer(texts, picked: ["ISO (Recommended)", nil]) == nil)
        #expect(BoardQuestion.answer(texts, picked: [nil, nil]) == nil)
        #expect(BoardQuestion.answer(texts, picked: ["ISO (Recommended)", "a file"]) == "1. Which date format? ISO\n2. Where do logs go? a file")
        #expect(BoardQuestion.answer([], picked: []) == nil)
        #expect(BoardQuestion.answer(texts, picked: ["stdout"]) == nil)
    }

    @Test func onlyAnOpenTaskForYouAsks() {
        #expect(BoardQuestion.asks(forWho: "you", state: "open", questions: 2))
        #expect(!BoardQuestion.asks(forWho: "you", state: "done", questions: 2))
        #expect(!BoardQuestion.asks(forWho: "anyone", state: "open", questions: 2))
        #expect(!BoardQuestion.asks(forWho: "you", state: "open", questions: 0))
    }
}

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

@Suite struct BoardQuestionTests {
    private let choices = ["Locale", "ISO (Recommended)", "Both"]

    @Test func onlyAnOpenTaskForYouWithChoicesAsks() {
        for state in ["open", "blocked", "doing", "waiting"] {
            #expect(BoardQuestion.asks(forWho: "you", state: state, choices: choices), "\(state)")
        }
        // Answered, or dropped by the agent: nobody waits for a tap.
        for state in ["done", "dropped", "review"] {
            #expect(!BoardQuestion.asks(forWho: "you", state: state, choices: choices), "\(state)")
        }
        #expect(!BoardQuestion.asks(forWho: "anyone", state: "open", choices: choices))
        #expect(!BoardQuestion.asks(forWho: "you", state: "open", choices: []))
        #expect(!BoardQuestion.asks(forWho: "you", state: "open", choices: nil), "an etd without choices")
    }

    @Test func theRecommendedOneComesFirstWithoutItsMark() {
        #expect(BoardQuestion.ordered(choices) == ["ISO (Recommended)", "Locale", "Both"])
        #expect(BoardQuestion.ordered(["A", "B"]) == ["A", "B"])
        #expect(BoardQuestion.recommended("ISO (recommended)"))
        #expect(!BoardQuestion.recommended("Recommended by Apple"))
        #expect(BoardQuestion.label("ISO (Recommended)") == "ISO")
        #expect(BoardQuestion.label("(Recommended)") == "(Recommended)", "nothing else to show")
        #expect(BoardQuestion.label("Locale") == "Locale")
    }

    /// etd adds the choices to the text for an older app; this one shows
    /// them as buttons, and the text without them.
    @Test func theTextLosesOnlyTheLinesForAnOlderApp() {
        let lines = "Choices:\n- Locale\n- ISO (Recommended)\n- Both"
        #expect(BoardQuestion.text("For the logs.\n\n" + lines, choices: choices) == "For the logs.")
        #expect(BoardQuestion.text(lines, choices: choices) == "")
        // Another list, or text after it: as it is.
        #expect(BoardQuestion.text("x\n\n" + lines + "\nmore", choices: choices) == "x\n\n" + lines + "\nmore")
        #expect(BoardQuestion.text("x\n\n" + lines, choices: ["Locale"]) == "x\n\n" + lines)
        #expect(BoardQuestion.text("x" + lines, choices: choices) == "x" + lines)
        #expect(BoardQuestion.text("Plain.", choices: []) == "Plain.")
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

/// Board #462: the Autopilot page's limits, models and projects.
@Suite struct AutopilotPageTests {
    @Test func anOlderEtdHasNoLimitsToChange() {
        #expect(AutopilotLimits(fiveHour: nil, weekly: 70) == nil)
        #expect(AutopilotLimits(fiveHour: 90, weekly: 75) == AutopilotLimits(fiveHour: 90, weekly: 75))
        #expect(AutopilotLimits.defaults == AutopilotLimits(fiveHour: 80, weekly: 70), "etd's D4")
    }

    @Test func aWindowIsNearItsLimitTenPointsBefore() {
        #expect(AutopilotLimits.level(used: 69.9, limit: 80) == .under)
        #expect(AutopilotLimits.level(used: 70, limit: 80) == .near)
        #expect(AutopilotLimits.level(used: 80, limit: 80) == .at)
        #expect(AutopilotLimits.level(used: 3, limit: 5) == .near)
    }

    @Test func aModelReadsAsItsFamilyOrItsFullName() {
        #expect(AutopilotModel.label(nil) == "Each machine's default")
        #expect(AutopilotModel.label(" ") == "Each machine's default")
        #expect(AutopilotModel.label("opus") == "Opus")
        #expect(AutopilotModel.label("claude-opus-5-6[1m]") == "claude-opus-5-6[1m]")
        #expect(AutopilotModel.presets.first == "")
    }

    @Test func approvedProjectsAreApart() {
        let offered = AutopilotProjects.offered(known: ["etd", "et-ios", "", "nixos-config"], approved: ["etd", "*", "old"])
        #expect(offered.free == ["et-ios", "nixos-config"])
        #expect(offered.approved == ["etd", "old"], "an approval of a project the Board has no task of shows too")
    }
}
