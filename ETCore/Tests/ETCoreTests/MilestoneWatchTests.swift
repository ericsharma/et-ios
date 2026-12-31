import Foundation
import Testing
@testable import ETCore

struct MilestoneWatchTests {
    private let now = Date(timeIntervalSince1970: 1_766_650_000)

    @Test func theTextOfASelection() {
        #expect(MilestoneWatch.text(fromSelection: "\n  Listening   on http://localhost:5173\nmore") == "Listening on http://localhost:5173")
        #expect(MilestoneWatch.text(fromSelection: "Upload\tcomplete") == "Upload complete")
        #expect(MilestoneWatch.text(fromSelection: " \n\t ") == nil)
        let long = String(repeating: "word ", count: 60)
        let cut = MilestoneWatch.text(fromSelection: long)!
        #expect(cut.count <= MilestoneWatch.longest && cut.hasSuffix("word"))
    }

    @Test func onceOrForAWhile() {
        #expect(MilestoneWatch.Wait.once.until(now: now) == nil)
        #expect(MilestoneWatch.Wait.hour.until(now: now) == 1_766_653_600)
        #expect(MilestoneWatch.Wait.allCases.count == 4)
    }

    @Test func unknownWordsStayUnknown() {
        #expect(MilestoneWatch.State("matched") == .matched)
        #expect(MilestoneWatch.State("paused") == .unknown("paused"))
    }

    private func entry(_ machine: String, _ number: UInt64, _ state: MilestoneWatch.State, created: UInt64 = 1_766_649_000,
                       at: UInt64? = nil) -> MilestoneWatch.Entry {
        MilestoneWatch.Entry(machine: machine, number: number, session: "build", text: "Listening on", created: created, until: nil,
                             state: state, at: at, why: "")
    }

    @Test func homeShowsWatchingThenRecentMatches() {
        let entries = [
            entry("mac", 1, .matched, at: 1_766_649_900), entry("mac", 2, .watching, created: 1_766_649_500),
            entry("mac", 3, .ended, at: 1_766_649_950), entry("hub", 1, .matched, at: 1_766_640_000), entry("hub", 2, .watching),
        ]
        #expect(MilestoneWatch.shown(entries, now: now).map(\.id) == ["mac/2/1766649500", "hub/2/1766649000", "mac/1/1766649000"])
    }

    /// A reconnect, a relaunch or a refresh never says a match twice; a
    /// machine's first look says none (its push went).
    @Test func eachMatchIsSaidOnce() {
        var said = MilestoneWatch.Announced()
        let watching = [entry("mac", 1, .watching)]
        #expect(said.take(watching, quiet: ["mac"]).isEmpty)
        let matched = [entry("mac", 1, .matched, at: 1_766_649_900)]
        #expect(said.take(matched).map(\.id) == ["mac/1/1766649000"])
        #expect(said.take(matched).isEmpty)
        // Saved and read again after a launch.
        var again = MilestoneWatch.Announced(said.ids)
        #expect(again.take(matched).isEmpty)
        // etd started again: number 1 is another watch.
        let anew = [entry("mac", 1, .matched, created: 1_766_649_800, at: 1_766_649_950)]
        #expect(again.take(anew).map(\.id) == ["mac/1/1766649800"])
        // Another machine's first look: its old match is not said.
        #expect(again.take(anew + [entry("hub", 4, .matched, at: 1_766_649_960)], quiet: ["hub"]).isEmpty)
    }
}
