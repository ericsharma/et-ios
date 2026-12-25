#if os(macOS)
import Testing
import ETOnboarding

/// `etd join`'s output on a failure, as etd v0.0.33 prints it (anyhow's
/// `Error: …`, then `Caused by:` when there is a cause).
@Suite struct JoinFailureTests {
    @Test func inviterOff() {
        // "Caused by" holds "used": not a used link.
        let output = """
        Error: reach the inviting machine

        Caused by:
            0: timed out
            1: timed out
            2: timed out
        """
        #expect(Onboarding.explainJoinFailure(output) == "The machine that made the link didn't answer. Is it on?")
    }

    @Test func wrongUsedOrExpired() {
        let output = "Error: this invite is wrong, used, or expired; run `etd invite` again\n"
        #expect(Onboarding.explainJoinFailure(output) == "The link is wrong, already used, or expired (links last 10 minutes). Make a new one.")
    }

    @Test func phoneLink() {
        let output = "Error: this link is for a phone or tablet, not a machine; make one with `etd invite --machine`\n"
        #expect(Onboarding.explainJoinFailure(output) == "This link is for a phone. Make one with `etd invite --machine`.")
    }

    @Test func tooManyTries() {
        let output = "Error: too many tries; wait a minute\n"
        #expect(Onboarding.explainJoinFailure(output) == "Too many tries. Wait a minute, then try again.")
    }

    @Test func otherErrorsAsEtdSaysThem() {
        let output = "Error: this machine is already in a network with other members (air, m1); joining another would leave them. Remove ~/.config/etd/network.json first if you mean it\n"
        #expect(Onboarding.explainJoinFailure(output) == output.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
#endif
