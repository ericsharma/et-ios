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
}
