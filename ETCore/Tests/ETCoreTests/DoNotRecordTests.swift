import Foundation
import Testing
@testable import ETCore

/// Board #396: Do not record on this device hides a live session's words at
/// once, as etd's `set_open` does when it hears of it, and nothing that was
/// on its way brings them back. Each kind of text has its own sentinel.
@Suite struct DoNotRecordTests {
    /// A Pi in a terminal and a managed one: the same rules.
    static let places = ["fix-login", "managed/0a1b2c3d"]

    private func snapshot(_ name: String, instance: String = "i1", withheld: Bool = false, failed: String? = "SENTINEL-ERROR",
                          reply: String = "SENTINEL-REPLY") -> Live.Snapshot {
        let managed = Live.isManaged(name)
        return Live.Snapshot(
            machine: "trigkey",
            session: Live.Session(instance: instance, generation: 2, agent: "pi", mmSession: managed ? "" : name, sessionId: "s1",
                                  state: "idle", can: ["prompt", "steer", "follow_up", "stop", "answer", "fork"],
                                  withheld: withheld, managed: managed ? name : nil),
            cwd: "/home/me/app", aborted: false, failed: failed, source: Live.Source(sessionId: "s0", entry: "e1"), leaf: "l9",
            model: "anthropic/claude-opus-5-6", context: 52_000, window: 200_000, pending: true, dialog: "Pick a file",
            text: Live.Text(id: 7, text: reply, done: false, entry: "e9"),
            tools: [Live.Tool(id: "t1", name: "bash", title: "SENTINEL-TOOL", state: "running", lines: 12, started: .now)],
            questions: [Live.Question(id: "q1", origin: "ask_owner", title: "SENTINEL-QUESTION", text: "SENTINEL-QUESTION-TEXT",
                                      choices: ["SENTINEL-CHOICE"], expires: .now.addingTimeInterval(300))],
            commands: [Live.Command(id: "c1", by: "phone", kind: "prompt", state: "done")],
            thinking: "medium", levels: ["off", "medium", "high"],
            models: [Live.Model(id: "anthropic/claude-opus-5-6", name: "Claude Opus 5.6", provider: "anthropic")],
            forks: [Live.ForkPoint(entry: "e1", text: "SENTINEL-FORK")],
            total: Live.Total(input: 95_000, output: 4_200, cacheRead: 0, cacheWrite: 0),
            notice: Live.Notice(level: "error", text: "SENTINEL-NOTICE", at: .now))
    }

    // MARK: - What goes, what stays

    @Test(arguments: places) func withholdingHidesEveryWordAsEtdDoes(_ name: String) {
        let before = snapshot(name)
        #expect(String(describing: before).contains("SENTINEL"))
        #expect(before.trouble?.text == "The last run failed: SENTINEL-ERROR")
        var hidden = before
        hidden.withhold()
        #expect(!String(describing: hidden).contains("SENTINEL"), "\(hidden)")
        #expect(hidden.session.withheld)
        #expect(hidden.trouble == nil, "no trouble card while paused")
        #expect(hidden.liveReply(entries: [], lastReply: nil) == nil)
        guard case .unavailable = hidden.forkPlan(at: Live.OwnerMessage(entry: "e1", text: "x"), before: [], pageLeaf: nil,
                                                  branch: nil) else {
            Issue.record("a fork is offered while it is not recorded")
            return
        }
        // Its state and numbers stay: what etd sends of a session that is not recorded.
        #expect(hidden.session.state == "idle" && hidden.pending && hidden.dialog == "Pick a file")
        #expect(hidden.contextLabel == before.contextLabel && hidden.totalLabel == before.totalLabel)
        #expect(hidden.model == before.model && hidden.thinking == "medium" && hidden.levels == before.levels)
        #expect(hidden.models == before.models && hidden.commands == before.commands && hidden.source == before.source)
    }

    @Test(arguments: places) func etdsOwnWordOfAFailureStays(_ name: String) {
        // etd withheld it already, and says only that the last run failed.
        var hidden = snapshot(name, withheld: true, failed: "error")
        hidden.withhold()
        #expect(hidden.failed == "error")
        #expect(hidden.trouble?.text == "The last run failed: error")
    }

    // MARK: - The switch (RecordingSwitches)

    @Test func theTapHidesAtOnceAndAStaleListCannotTurnItBack() {
        var switches = RecordingSwitches()
        switches.listed(["trigkey": ["fix-login": false]], request: 1)
        #expect(switches.revision(machine: "trigkey", mmSession: "fix-login") == 0)
        // List 2 is asked for, then the owner taps Do not record.
        switches.want(true, machine: "trigkey", mmSession: "fix-login")
        #expect(switches.isPaused(machine: "trigkey", mmSession: "fix-login"))
        #expect(switches.revision(machine: "trigkey", mmSession: "fix-login") == 1)
        switches.confirmed(true, machine: "trigkey", mmSession: "fix-login", lists: 2)
        // List 2, made before that, comes back: still paused.
        switches.listed(["trigkey": ["fix-login": false]], request: 2)
        #expect(switches.isPaused(machine: "trigkey", mmSession: "fix-login"))
        #expect(switches.revision(machine: "trigkey", mmSession: "fix-login") == 1)
        // A list asked for after the archive confirmed it is its word: the
        // iPad said Record again meanwhile.
        switches.listed(["trigkey": ["fix-login": false]], request: 3)
        #expect(!switches.isPaused(machine: "trigkey", mmSession: "fix-login"))
        #expect(switches.revision(machine: "trigkey", mmSession: "fix-login") == 2)
        // Other sessions are their own.
        #expect(!switches.isPaused(machine: "trigkey", mmSession: "managed/0a1b2c3d"))
        #expect(switches.revision(machine: "gmktec", mmSession: "fix-login") == 0)
    }

    @Test func aRefusedTapCountsTheArchiveAgain() {
        var switches = RecordingSwitches()
        switches.want(true, machine: "trigkey", mmSession: "fix-login")
        switches.failed(true, machine: "trigkey", mmSession: "fix-login")
        #expect(!switches.isPaused(machine: "trigkey", mmSession: "fix-login"))
        #expect(switches.revision(machine: "trigkey", mmSession: "fix-login") == 2)
        // Two quick taps: the first went through, the second failed. The
        // archive does not record it, so neither does this device show it.
        switches.want(true, machine: "trigkey", mmSession: "fix-login")
        switches.want(false, machine: "trigkey", mmSession: "fix-login")
        switches.confirmed(true, machine: "trigkey", mmSession: "fix-login", lists: 0)
        #expect(!switches.isPaused(machine: "trigkey", mmSession: "fix-login"), "the later tap shows")
        switches.failed(false, machine: "trigkey", mmSession: "fix-login")
        #expect(switches.isPaused(machine: "trigkey", mmSession: "fix-login"))
    }

    // MARK: - Pause, a delayed feed, a reconnect, Record again (LiveWithholding)

    @Test(arguments: places) func pauseHidesWhatIsThereAndWhatComes(_ name: String) {
        var shown = LiveWithholding()
        shown.took("i1", asked: 0)
        #expect(shown.shown(snapshot(name), paused: false, revision: 0).text?.text == "SENTINEL-REPLY")
        // The tap: revision 1. What the page has goes at once.
        #expect(shown.shown(snapshot(name), paused: true, revision: 1).text == nil)
        // A delayed update of the feed, asked for before the tap (etd did not
        // hear of it yet): no words.
        shown.took("i1", asked: 0)
        let late = shown.shown(snapshot(name, reply: "SENTINEL-LATE"), paused: true, revision: 1)
        #expect(!String(describing: late).contains("SENTINEL"))
        #expect(!shown.asksAnew("i1", paused: true, revision: 1), "no new follow while it is not recorded")
    }

    @Test(arguments: places) func recordAgainShowsWordsOnlyFromANewRequest(_ name: String) {
        var shown = LiveWithholding()
        // The follow began before the pause; the pause (1) and Record again (2).
        shown.took("i1", asked: 0)
        // The old feed's next update: it may have the words written while
        // paused. Hidden, and the follow asks anew.
        let stale = shown.shown(snapshot(name, reply: "SENTINEL-WHILE-PAUSED"), paused: false, revision: 2)
        #expect(!String(describing: stale).contains("SENTINEL"))
        #expect(shown.asksAnew("i1", paused: false, revision: 2))
        // A reconnect while it was paused (asked at 1) is old too.
        shown.took("i1", asked: 1)
        #expect(shown.shown(snapshot(name), paused: false, revision: 2).text == nil)
        #expect(shown.asksAnew("i1", paused: false, revision: 2))
        // etd's answer to the new follow: its words show.
        shown.took("i1", asked: 2)
        #expect(shown.shown(snapshot(name, reply: "Fresh"), paused: false, revision: 2).text?.text == "Fresh")
        #expect(!shown.asksAnew("i1", paused: false, revision: 2))
        #expect(shown.shows("i1", paused: false, revision: 2))
    }

    @Test func anotherProcessUnderTheSameNameStartsClean() {
        var shown = LiveWithholding()
        shown.took("i1", asked: 0)
        shown.forget("i1")
        // A new instance, first asked for after the switches.
        #expect(shown.shows("i2", paused: false, revision: 3))
        shown.took("i2", asked: 3)
        #expect(shown.shown(snapshot("fix-login", instance: "i2"), paused: false, revision: 3).text != nil)
        #expect(!shown.asksAnew("i1", paused: false, revision: 3), "a forgotten one asks nothing")
    }
}
