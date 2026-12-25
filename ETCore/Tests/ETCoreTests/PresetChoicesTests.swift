import Testing
@testable import ETCore

@Suite struct PresetChoicesTests {
    @Test func eachMachineKeepsItsOwn() {
        var choices = PresetChoices<String>()
        choices.choose("codex", machine: "trigkey", name: "work")
        #expect(choices.preset(machine: "trigkey", name: "work") == "codex")
        #expect(choices.preset(machine: "gmktec", name: "work") == nil)
        choices.choose("shell", machine: "gmktec", name: "work")
        #expect(choices.preset(machine: "trigkey", name: "work") == "codex")
        // As it is stored.
        #expect(PresetChoices(choices.chosen).preset(machine: "gmktec", name: "work") == "shell")
    }

    @Test func aChoiceSavedByNameStays() {
        var choices = PresetChoices(["work": "codex"])
        #expect(choices.preset(machine: "trigkey", name: "work") == "codex")
        #expect(choices.preset(machine: "gmktec", name: "work") == "codex")
        // A new choice on one machine is that machine's only.
        choices.choose("shell", machine: "trigkey", name: "work")
        #expect(choices.preset(machine: "trigkey", name: "work") == "shell")
        #expect(choices.preset(machine: "gmktec", name: "work") == "codex")
    }

    @Test func aChoiceFollowsANewName() {
        var choices = PresetChoices(["trigkey/work": "codex", "gmktec/work": "shell"])
        choices.rename(machine: "trigkey", from: "work", to: "site")
        #expect(choices.chosen == ["trigkey/site": "codex", "gmktec/work": "shell"])
        // One chosen by the name alone: this session keeps it, the others too.
        choices = PresetChoices(["work": "codex"])
        choices.rename(machine: "trigkey", from: "work", to: "site")
        #expect(choices.preset(machine: "trigkey", name: "site") == "codex")
        #expect(choices.preset(machine: "gmktec", name: "work") == "codex")
        // The new name had one from an ended session: that is not this one's.
        choices = PresetChoices(["trigkey/site": "shell"])
        choices.rename(machine: "trigkey", from: "work", to: "site")
        #expect(choices.preset(machine: "trigkey", name: "site") == nil)
    }
}
