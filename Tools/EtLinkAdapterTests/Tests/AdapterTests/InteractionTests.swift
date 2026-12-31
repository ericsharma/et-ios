@testable import AppShared
import ETCore
import EtLink
import Foundation
import Testing

/// One session's state on Home and Read, as LiveDesk.take keeps it: from the
/// app's conversion of each EtLink update, the same ETCore transitions in the
/// same order. LiveDesk itself needs the app's Logbook and connections; what
/// it adds is where each instance runs and the follow's retries.
struct Desk {
    var snapshot: Live.Snapshot?
    var asks: [LiveAsk] = []
    var outbox = LiveOutbox()
    var settings = LiveSettings()

    mutating func take(_ record: LiveUpdate) {
        let update = Live.Update(record)
        snapshot = update.snapshot
        asks = update.snapshot.asks(after: asks, closed: update.closed)
        outbox.follow(update.snapshot)
        _ = settings.follow(update.snapshot)
    }
}

/// Synthetic sessions on etd's fixture: what each page offers and keeps,
/// through the app's conversions (Board #402).
@Suite struct InteractionTests {
    static func record(_ change: (inout Live.Snapshot) -> Void = { _ in }) throws -> LiveSnapshot {
        var snapshot = try Sample.fullSnapshot()
        change(&snapshot)
        return LiveSnapshot(snapshot)
    }

    static func command(_ id: String, _ kind: String, _ state: String, why: String? = nil) -> Live.Command {
        Live.Command(id: id, by: "phone", kind: kind, state: state, why: why, at: Date(timeIntervalSince1970: 1_798_329_600.5))
    }

    /// What this device may send comes from etd's `can` for it, also from an
    /// older etd or a session in a terminal: never from a version.
    @Test func olderCapabilitySets() throws {
        // A Pi in a terminal (0.0.52's first live set): no managed commands.
        let terminal = Live.Snapshot(try Self.record { $0.session.managed = nil; $0.session.can = ["prompt", "steer", "follow_up", "stop", "answer"] })
        #expect(terminal.offer == .busy(steer: true, queue: true))
        #expect(terminal.stops)
        #expect(!terminal.session.can(.setModel) && !terminal.session.can(.fork) && !terminal.session.can(.answerText))
        // A device that may only look (etd sends no `can`).
        let viewer = Live.Snapshot(try Self.record { $0.session.can = [] })
        guard case .none = viewer.offer else { Issue.record("a viewer can send: \(viewer.offer)"); return }
        #expect(!viewer.stops)
        // Its process runs, but etd hears nothing.
        let detached = Live.Snapshot(try Self.record { $0.session.state = "detached" })
        guard case .none = detached.offer else { Issue.record("a detached session takes words: \(detached.offer)"); return }
        // Idle, with prompt: Send.
        let idle = Live.Snapshot(try Self.record {
            $0.session.state = "idle"; $0.tools = []; $0.text?.done = true; $0.commands = []
        })
        #expect(idle.offer == .send)
    }

    /// An agent of a newer etd: its live view works by `can`, with no profile
    /// and no transcript reader here.
    @Test func anUnknownAgent() throws {
        let snapshot = Live.Snapshot(try Self.record { $0.session.agent = "a-newer-agent" })
        #expect(snapshot.session.agent == "a-newer-agent")
        #expect(AgentProfile.profile(id: "a-newer-agent") == nil)
        #expect(EtLinkTurns.reader(LogbookKey(machine: "trigkey", sessionId: snapshot.session.sessionId), agent: "a-newer-agent") == nil)
        #expect(snapshot.offer == .busy(steer: true, queue: true))
        #expect(snapshot.liveReply(entries: [], lastReply: nil) != nil)
    }

    /// The live reply goes once the transcript has it (its entry), or, done
    /// and replayed after a reconnect, when it is the last reply already.
    @Test func theLiveReplyAndTheTranscript() throws {
        let snapshot = Live.Snapshot(try Self.record { $0.text = Live.Text(id: 3, text: "The tests pass. ", done: false, entry: "e9") })
        #expect(snapshot.liveReply(entries: [], lastReply: nil)?.text == "The tests pass. ")
        #expect(snapshot.liveReply(entries: ["e9"], lastReply: nil) == nil)
        let replayed = Live.Snapshot(try Self.record { $0.text = Live.Text(id: 4, text: "Done. ", done: true, entry: nil) })
        #expect(replayed.liveReply(entries: [], lastReply: "The tests pass.\n\nDone.") == nil)
        #expect(replayed.liveReply(entries: [], lastReply: "Something else") != nil)
    }

    /// A fork this device asked for shows as asked until Pi's word comes in
    /// the feed: its command, by id, done, and the new conversation that
    /// names the one it was asked in and its entry (Board #395).
    @Test func aForkWaitsForPisWord() throws {
        var desk = Desk()
        desk.take(LiveUpdate(snapshot: try Self.record(), closed: [], fresh: true))
        let session = try #require(desk.snapshot?.session)
        _ = desk.settings.ask(.fork(entry: "b1c2d3e4"), in: session, id: "f1")
        let asked = desk.settings.answered(.answered(Self.command("f1", "fork", "started")), id: "f1", kind: .fork(entry: "b1c2d3e4"),
                                           instance: session.instance, now: desk.snapshot)
        #expect(asked.status == .asking)
        #expect(asked.note == "Asking Pi to fork…")
        // Another device's command in the feed changes nothing here.
        desk.take(LiveUpdate(snapshot: try Self.record { $0.commands = [Self.command("x9", "fork", "done")] }, closed: [], fresh: false))
        #expect(desk.settings[session.instance]?.status == .asking)
        // Done, in the same conversation: not yet.
        desk.take(LiveUpdate(snapshot: try Self.record { $0.commands = [Self.command("f1", "fork", "done")] }, closed: [], fresh: false))
        #expect(desk.settings[session.instance]?.status == .asking)
        // The new conversation, with that one and the entry as its source.
        desk.take(LiveUpdate(snapshot: try Self.record {
            $0.session.generation += 1
            $0.session.sessionId = "forked-1"
            $0.source = Live.Source(sessionId: session.sessionId, entry: "b1c2d3e4")
            $0.commands = [Self.command("f1", "fork", "done")]
        }, closed: [], fresh: true))
        #expect(desk.settings[session.instance]?.status == .done)

        var refused = LiveSetting(kind: .fork(entry: nil))
        refused.take(.answered(Self.command("f2", "fork", "refused", why: "busy")))
        guard case .refused = refused.status else { Issue.record("a refused fork: \(refused.status)"); return }
        var lost = LiveSetting(kind: .fork(entry: nil))
        lost.take(.uncertain("No answer"))
        #expect(lost.note?.hasPrefix("Nobody can say if Pi got it") == true)
    }

    /// Not recorded: etd sends no words of it, and Do not record on this
    /// device hides the words it had.
    @Test func privacy() throws {
        let withheld = Live.Snapshot(try Self.record { $0.session.withheld = true })
        #expect(withheld.liveReply(entries: [], lastReply: nil) == nil)
        var paused = Live.Snapshot(try Self.record())
        paused.withhold()
        #expect(paused.session.withheld && paused.text == nil && paused.questions.isEmpty)
        #expect(paused.tools.allSatisfy { $0.title == nil } && !paused.tools.isEmpty)
        #expect(paused.context != nil, "its numbers stay")
        withKnownIssue("Board #396: Do not record keeps the last failure, the notice and the fork previews, which etd clears") {
            #expect(paused.failed == nil)
            #expect(paused.notice == nil)
            #expect(paused.forks.isEmpty)
        }
    }

    /// After the app was in the background, the follow starts anew (a fresh
    /// update): a question that is gone is stale here, with how it closed;
    /// commands get their last word from the replay.
    @Test func aReplayAfterTheBackground() throws {
        var desk = Desk()
        desk.take(LiveUpdate(snapshot: try Self.record(), closed: [], fresh: true))
        #expect(desk.asks.map(\.question.id) == ["q1"] && desk.asks[0].isOpen)
        desk.outbox.add(id: "c7", instance: desk.snapshot!.session.instance, generation: desk.snapshot!.session.generation,
                        action: .steer, text: "Faster")
        desk.outbox.take(.answered(Self.command("c7", "steer", "started")), for: "c7")
        #expect(desk.outbox.items[0].status == .submitted)
        desk.take(LiveUpdate(snapshot: try Self.record { $0.questions = []; $0.commands = [Self.command("c7", "steer", "done")] },
                             closed: [LiveClosed(id: "q1", how: "answered")], fresh: true))
        #expect(desk.asks.map(\.state) == [.stale(Live.closed("answered"))])
        #expect(desk.outbox.items[0].status == .finished(aborted: false))
        // Gone with no word on how: still stale, never open.
        var other = Desk()
        other.take(LiveUpdate(snapshot: try Self.record(), closed: [], fresh: true))
        other.take(LiveUpdate(snapshot: try Self.record { $0.questions = [] }, closed: [], fresh: true))
        #expect(other.asks.map(\.state) == [.stale(Live.closed(""))])
    }

    /// A word for another conversation, another process or another command
    /// is not taken as this one's.
    @Test func staleReplies() throws {
        var desk = Desk()
        let first = try Self.record()
        desk.take(LiveUpdate(snapshot: first, closed: [], fresh: true))
        desk.outbox.add(id: "c8", instance: first.session.instance, generation: first.session.generation, action: .prompt, text: "Go on")
        desk.outbox.set("c8", .submitted)
        // The command list has only another device's command: no change.
        desk.take(LiveUpdate(snapshot: try Self.record { $0.commands = [Self.command("zz", "prompt", "done")] }, closed: [], fresh: false))
        #expect(desk.outbox.items[0].status == .submitted)
        // The agent went on with another conversation: nobody knows.
        desk.take(LiveUpdate(snapshot: try Self.record { $0.session.generation += 1; $0.commands = [Self.command("c8", "prompt", "done")] },
                             closed: [], fresh: true))
        guard case .uncertain = desk.outbox.items[0].status else { Issue.record("\(desk.outbox.items[0].status)"); return }
        // Another process under the same name: its old question is over.
        var asks = Desk()
        asks.take(LiveUpdate(snapshot: try Self.record(), closed: [], fresh: true))
        asks.take(LiveUpdate(snapshot: try Self.record { $0.session.instance = "another-process" }, closed: [], fresh: true))
        #expect(asks.asks.contains { $0.instance == "another-process" && $0.isOpen })
        #expect(asks.asks.contains { $0.instance != "another-process" && !$0.isOpen })
        // An answer checked against a session whose question is gone sends nothing.
        let card = try #require(asks.asks.first { !$0.isOpen })
        #expect(card.check(asks.snapshot) != nil)
    }

    /// No answer: asked again with the same id, then uncertain, never sent
    /// a third time by itself; a refusal after a lost try is uncertain too.
    /// A cancelled send ends uncertain.
    @Test func cancellationAndRetries() async throws {
        var calls: [Bool] = []
        let lost = await Live.deliver(pause: { _ in }) { again in
            calls.append(again)
            throw Live.Failure.link("No answer from trigkey")
        }
        #expect(lost == .uncertain("No answer from trigkey") && calls == [false, true, true])
        var tries = 0
        let afterLost = await Live.deliver(pause: { _ in }) { _ in
            tries += 1
            throw tries == 1 ? Live.Failure.link("no answer") : IrohHost.live(LiveError.Refused(code: "busy", message: "busy"))
        }
        #expect(afterLost == .uncertain("busy"))
        let refused = await Live.deliver(pause: { _ in }) { _ in throw IrohHost.live(LiveError.Gone(message: "it ended")) }
        #expect(refused == .failed(.gone("it ended")))
        let cancelled = await Live.deliver(pause: { _ in }) { _ in throw CancellationError() }
        guard case .uncertain = cancelled else { Issue.record("a cancelled send: \(cancelled)"); return }
        // A question that the agent cancels is over on the card.
        var desk = Desk()
        desk.take(LiveUpdate(snapshot: try Self.record(), closed: [], fresh: true))
        desk.take(LiveUpdate(snapshot: try Self.record { $0.questions = [] }, closed: [LiveClosed(id: "q1", how: "cancelled")], fresh: false))
        #expect(desk.asks.map(\.state) == [.stale(Live.closed("cancelled"))])
        #expect(LiveAsk.state(after: .answered(Self.command("a1", "answer", "refused", why: "gone")), choice: 0) == .stale(Live.refusal("gone")))
    }
}
