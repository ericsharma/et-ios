import Testing
@testable import ETCore

/// The orders from Board #182, as AppModel meets them.
@Suite struct PushAnswersTests {
    @Test func twoAnswersFromTheLockScreen() {
        var answers = PushAnswers()
        answers.begin()
        answers.begin()
        // The first one ends while the second still waits for its reply.
        let first = answers.end()
        #expect(!first)
        let second = answers.end()
        #expect(second)
    }

    @Test func oneAnswer() {
        var answers = PushAnswers()
        answers.begin()
        let last = answers.end()
        #expect(last)
    }

    @Test func aThirdStartsBeforeTheSecondEnds() {
        var answers = PushAnswers()
        answers.begin()
        answers.begin()
        let first = answers.end()
        answers.begin()
        let second = answers.end()
        let third = answers.end()
        #expect(!first && !second && third)
        #expect(answers.running == 0)
    }
}
