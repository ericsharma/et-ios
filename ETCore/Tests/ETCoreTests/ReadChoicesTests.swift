import Testing
@testable import ETCore

@Suite struct ReadChoicesTests {
    @Test func aPageUntilTheOwnerChooses() {
        var choices = ReadChoices()
        #expect(choices.reads("trigkey/etd"))
        choices.choose("trigkey/etd", reads: false)
        #expect(!choices.reads("trigkey/etd"))
        #expect(choices.reads("gmktec/etd"))
        // As it is stored.
        #expect(!ReadChoices(choices.chosen).reads("trigkey/etd"))
        choices.choose("trigkey/etd", reads: true)
        #expect(choices.reads("trigkey/etd"))
    }

    @Test func aChoiceEndsWithItsSession() {
        var choices = ReadChoices(["trigkey/etd": false, "trigkey/claude": false, "trigkey-2/etd": false])
        choices.keep(["claude", "bash"], on: "trigkey")
        #expect(choices.chosen == ["trigkey/claude": false, "trigkey-2/etd": false])
        choices.keep([], on: "trigkey-2")
        #expect(choices.reads("trigkey-2/etd"))
    }

    @Test func aChoiceFollowsANewName() {
        var choices = ReadChoices(["trigkey/claude": false])
        choices.rename("trigkey/claude", to: "trigkey/site")
        #expect(choices.chosen == ["trigkey/site": false])
        // The new name had one from an ended session: that is not this one's.
        choices.rename("trigkey/other", to: "trigkey/site")
        #expect(choices.chosen.isEmpty)
    }
}
