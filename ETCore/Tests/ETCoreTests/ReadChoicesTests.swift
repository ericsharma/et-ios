import Testing
@testable import ETCore

@Suite struct ReadChoicesTests {
    @Test func theDeviceDecidesUntilTheOwnerDoes() {
        var phone = ReadChoices(first: true), pad = ReadChoices(first: false)
        #expect(phone.reads("trigkey/etd"))
        #expect(!pad.reads("trigkey/etd"))
        phone.choose("trigkey/etd", reads: false)
        pad.choose("trigkey/etd", reads: true)
        #expect(!phone.reads("trigkey/etd"))
        #expect(pad.reads("trigkey/etd"))
        #expect(phone.reads("gmktec/etd"))
        // As it is stored.
        #expect(!ReadChoices(phone.chosen, first: true).reads("trigkey/etd"))
    }

    @Test func aChoiceEndsWithItsSession() {
        var choices = ReadChoices(["trigkey/etd": false, "trigkey/claude": false, "trigkey-2/etd": false], first: true)
        choices.keep(["claude", "bash"], on: "trigkey")
        #expect(choices.chosen == ["trigkey/claude": false, "trigkey-2/etd": false])
        choices.keep([], on: "trigkey-2")
        #expect(choices.reads("trigkey-2/etd"))
    }

    @Test func aChoiceFollowsANewName() {
        var choices = ReadChoices(["trigkey/claude": false], first: true)
        choices.rename("trigkey/claude", to: "trigkey/site")
        #expect(choices.chosen == ["trigkey/site": false])
        // The new name had one from an ended session: that is not this one's.
        choices.rename("trigkey/other", to: "trigkey/site")
        #expect(choices.chosen.isEmpty)
    }
}
