import Testing
@testable import ETCore

/// Board #174: a written answer the agent did not get is not lost.
@Suite struct AnswerResultTests {
    @Test func aMovedOnAnswerEndsTheQuestion() {
        // The reply sheet closes; its text goes under the agent's page.
        #expect(AnswerResult.sent.settled)
        #expect(AnswerResult.movedOn.settled)
        // After a failure the sheet stays open with the text.
        #expect(!AnswerResult.failed("Not connected").settled)
    }

    @Test func aKeptAnswerGoesAfterTheDraft() {
        #expect(MessageDraft.adding("Use the old API", to: "") == "Use the old API")
        #expect(MessageDraft.adding("Use the old API", to: "First,") == "First, Use the old API")
        #expect(MessageDraft.adding("Use the old API", to: "First,\n") == "First,\nUse the old API")
    }
}
