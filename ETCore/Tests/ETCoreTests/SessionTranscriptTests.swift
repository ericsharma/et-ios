import Foundation
import Testing
@testable import ETCore

@Suite struct SessionTranscriptTests {
    private let noon = Date(timeIntervalSince1970: 1_798_000_000)

    @Test func aTranscriptIsYoungerThanItsSession() {
        #expect(SessionTranscript.belongs(last: noon + 60, started: noon, command: "claude"))
        // Two clocks.
        #expect(SessionTranscript.belongs(last: noon - 5, started: noon, command: "claude"))
        // The machine does not say when it began.
        #expect(SessionTranscript.belongs(last: noon, started: nil, command: "claude"))
    }

    @Test func anEndedAgentsTranscriptIsNotTheNextOnes() {
        #expect(!SessionTranscript.belongs(last: noon - 11 * 86400, started: noon, command: "claude"))
        #expect(!SessionTranscript.belongs(last: noon - 60, started: noon, command: "/bin/claude Clean the build folder"))
    }

    @Test func afterARestartTheConversationGoesOn() {
        for command in ["claude --continue", "claude --dangerously-skip-permissions --continue", "claude --resume 7f3a", "claude --resume=7f3a", "claude -c"] {
            #expect(SessionTranscript.belongs(last: noon - 3600, started: noon, command: command))
        }
    }
}
