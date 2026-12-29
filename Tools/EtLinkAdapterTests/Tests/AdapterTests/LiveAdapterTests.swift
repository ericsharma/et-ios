@testable import AppShared
import ETCore
import EtLink
import Foundation
import Testing

/// The app's conversions of EtLink's live records (App/Shared/Iroh.swift),
/// with live.json's and agents.json's values: what goes in comes back. etd's
/// contract test checks the JSON against its Rust types; uniffi makes the
/// records from those; this checks the last step, the app's own.
@Suite struct LiveAdapterTests {
    @Test func theSnapshotOfTheFixture() throws {
        let fixture = try Sample.snapshot()
        #expect(Live.Snapshot(LiveSnapshot(fixture)) == fixture)
    }

    /// Every field set: a conversion that leaves one out (its default) fails.
    @Test func everyFieldOfASnapshot() throws {
        let full = try Sample.fullSnapshot()
        #expect(unset(full) == [], "the sample must set every field, or a dropped one goes unseen")
        #expect(Live.Snapshot(LiveSnapshot(full)) == full)
    }

    @Test func aStartedManagedSession() throws {
        let session = try Fixture.decode(Live.Session.self, try #require(try Fixture.live("started")["session"]))
        #expect(unset(session) == [])
        #expect(Live.Session(LiveSession(session)) == session)
    }

    @Test func aCommandsLastWord() throws {
        let command = try Fixture.decode(Live.Command.self, try #require(try Fixture.live("command")["command"]))
        #expect(unset(command) == [])
        #expect(command.state == "refused")
        #expect(Live.Command(LiveCommandState(command)) == command)
    }

    @Test func agentsLiveSessionsAndManaged() throws {
        let agents = try #require(try Fixture.json("agents.json") as? [String: Any])
        let live = try #require(agents["live"] as? [String: Any])
        let sessions = try Fixture.decode([Live.Session].self, try #require(live["sessions"]))
        #expect(!sessions.isEmpty)
        #expect(sessions.map { Live.Session(LiveSession($0)) } == sessions)
        var managed = try Fixture.decode(Live.Managed.self, try #require(live["managed"]))
        // The fixture's ended; a synthetic one that runs has an instance and
        // no end. Between them every field is set.
        var running = managed.sessions[0]
        (running.name, running.state, running.instance, running.ended) = ("managed/1b2c3d4e", "running", "8b2d3f7f0e8b4c0c9d0a1b2c3d4e5f62", nil)
        managed.sessions.append(running)
        #expect(Set(unset(managed.sessions[0])).isDisjoint(with: unset(running)))
        #expect(Live.Managed(LiveManaged(managed)) == managed)
    }

    /// A step of the follow: the questions that closed in it, and whether it
    /// starts anew (a gap, another conversation).
    @Test func anUpdate() throws {
        let full = try Sample.fullSnapshot()
        let update = LiveUpdate(snapshot: LiveSnapshot(full), closed: [LiveClosed(id: "q0", how: "expired")], fresh: true)
        #expect(Live.Update(update) == Live.Update(snapshot: full, closed: [Live.Closed(id: "q0", how: "expired")], fresh: true))
        let step = LiveUpdate(snapshot: LiveSnapshot(full), closed: [], fresh: false)
        #expect(Live.Update(step).fresh == false)
    }

    /// Each order of the pages goes as its own command.
    @Test func ordersAsCommands() {
        let pairs: [(Live.Order, LiveCommand)] = [
            (.prompt("Fix it"), .prompt(text: "Fix it")),
            (.steer("Faster"), .steer(text: "Faster")),
            (.followUp("Then the docs"), .followUp(text: "Then the docs")),
            (.stop, .stop),
            (.answer(question: "q1", choice: 1), .answer(question: "q1", choice: 1)),
            // A choice below 0 never wraps around to a huge one.
            (.answer(question: "q1", choice: -1), .answer(question: "q1", choice: 0)),
            (.answerText(question: "q2", text: "main"), .answerText(question: "q2", text: "main")),
            (.dismiss(question: "q2"), .dismiss(question: "q2")),
            (.setModel("anthropic/claude-opus-5-6"), .setModel(model: "anthropic/claude-opus-5-6")),
            (.setThinking("high"), .setThinking(level: "high")),
            (.fork(entry: "b1c2d3e4"), .fork(entry: "b1c2d3e4")),
            (.fork(entry: nil), .fork(entry: nil)),
            (.close, .close),
        ]
        for (order, command) in pairs { #expect(LiveCommand(order) == command, "\(order)") }
    }

    /// EtLink's errors as the pages say them; live.json's error (an etd that
    /// speaks another version) is `unsupported`.
    @Test func errors() throws {
        let error = try Fixture.live("error")
        let message = try #require(error["message"] as? String)
        #expect(IrohHost.live(LiveError.Unsupported(message: message)) == .unsupported(message))
        #expect(IrohHost.live(LiveError.Gone(message: "no such instance")) == .gone("no such instance"))
        #expect(IrohHost.live(LiveError.Refused(code: "busy", message: "too many follow")) == .refused(code: "busy", message: "too many follow"))
        #expect(IrohHost.live(LiveError.Link(error: .Unreachable(message: "no path"))) == .link("Can't reach etd: no path")
            || IrohHost.live(LiveError.Link(error: .Unreachable(message: "no path"))).message.contains("no path"))
        #expect(IrohHost.live(CancellationError()).message.contains("CancellationError"))
    }
}
