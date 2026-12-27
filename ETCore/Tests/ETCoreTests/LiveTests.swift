import Foundation
import Testing
@testable import ETCore

/// plans/011's acceptance, as the page's rules meet it: a slow tool, two
/// queued prompts, an interrupted send, a replay, answers from two devices,
/// an expired question, a name used again, an absent capability.
@Suite struct LiveTests {
    private static let all = ["prompt", "steer", "follow_up", "stop", "answer"]

    private func snapshot(_ state: String, can: [String] = all, instance: String = "i1", generation: UInt64 = 1,
                          pending: Bool = false, text: Live.Text? = nil, tools: [Live.Tool] = [],
                          questions: [Live.Question] = [], commands: [Live.Command] = [], withheld: Bool = false) -> Live.Snapshot {
        Live.Snapshot(machine: "trigkey",
                      session: Live.Session(instance: instance, generation: generation, agent: "pi", mmSession: "fix-login",
                                            sessionId: "s1", state: state, can: can, withheld: withheld),
                      pending: pending, text: text, tools: tools, questions: questions, commands: commands)
    }

    private let tool = Live.Tool(id: "t1", name: "bash", title: "cargo test", state: "running", lines: 12, started: .now)
    private let question = Live.Question(id: "q1", origin: "ask_owner", title: "Which branch?", text: "Both build.",
                                         choices: ["main", "next"], expires: .now.addingTimeInterval(300))

    // MARK: - What the field offers

    @Test func idleSends() {
        #expect(snapshot("idle").offer == .send)
        #expect(!snapshot("idle").stops)
    }

    @Test func slowToolOffersSteerAndQueueAndStop() {
        let busy = snapshot("busy", tools: [tool])
        #expect(busy.offer == .busy(steer: true, queue: true))
        #expect(busy.stops)
        #expect(busy.running.map(\.title) == ["cargo test"])
    }

    @Test func onlyAdvertisedActions() {
        // An agent that takes follow-ups but no steer.
        #expect(snapshot("busy", can: ["prompt", "follow_up"]).offer == .busy(steer: false, queue: true))
        #expect(!snapshot("busy", can: ["prompt", "follow_up"]).stops)
        // Busy with neither: nothing to send, and no terminal either.
        guard case .none = snapshot("busy", can: ["prompt"]).offer else { Issue.record("offered a send"); return }
        guard case .none = snapshot("idle", can: ["steer"]).offer else { Issue.record("offered a prompt"); return }
    }

    @Test func viewOnlyAndDetachedSendNothing() {
        #expect(snapshot("idle", can: []).offer == .none("View only: this device can watch, not send."))
        guard case .none = snapshot("detached").offer else { Issue.record("sent to a detached agent"); return }
    }

    @Test func waitingForItsOwnQuestionStillWorks() {
        // ask_owner is a tool that runs: steer and queue, not a prompt.
        let asking = snapshot("waiting", tools: [tool], questions: [question])
        #expect(asking.working)
        #expect(asking.offer == .busy(steer: true, queue: true))
        // An extension's question while idle: a prompt is fine.
        #expect(snapshot("waiting", questions: [question]).offer == .send)
    }

    @Test func stopSaysWhatHappensToTheQueue() {
        #expect(snapshot("busy", pending: true).stopNote.contains("goes back into the editor of its terminal"))
        #expect(snapshot("busy").stopNote == "Stop ends the current run.")
    }

    @Test func contextInWords() {
        var busy = snapshot("busy")
        (busy.context, busy.window) = (52000, 200_000)
        #expect(busy.contextLabel == "52k of 200k tokens (26%)")
        busy.window = nil
        #expect(busy.contextLabel == "52k tokens")
    }

    // MARK: - Sending once at most

    @Test func interruptedSendAsksAgainWithTheSameCommand() async {
        var agains: [Bool] = []
        let sent = await Live.deliver(pause: { _ in }) { again in
            agains.append(again)
            if agains.count == 1 { throw Live.Failure.link("connection lost") }
            return Live.Command(id: "c1", kind: "prompt", state: "unknown", why: "sent")
        }
        #expect(agains == [false, true])
        #expect(sent == .answered(Live.Command(id: "c1", kind: "prompt", state: "unknown", why: "sent")))
        var box = LiveOutbox()
        box.add(id: "c1", instance: "i1", generation: 1, action: .prompt, text: "hi")
        box.take(sent, for: "c1")
        #expect(box.items[0].status == .uncertain("Last known: sent"))
    }

    @Test func noAnswerAtAllIsUncertainNeverTerminal() async {
        var tries = 0
        let sent = await Live.deliver(pause: { _ in }) { _ in
            tries += 1
            throw Live.Failure.link("timed out")
        }
        #expect(tries == 3)
        #expect(sent == .uncertain("timed out"))
    }

    @Test func aRefusalAfterNoAnswerIsStillUncertain() async {
        var tries = 0
        let sent = await Live.deliver(pause: { _ in }) { _ in
            tries += 1
            if tries == 1 { throw Live.Failure.link("cut off") }
            throw Live.Failure.gone("no such instance")
        }
        #expect(sent == .uncertain("no such instance"))
    }

    @Test func aFirstRefusalIsRejected() async {
        let sent = await Live.deliver(pause: { _ in }) { _ in throw Live.Failure.refused(code: "busy", message: "too many follow") }
        #expect(sent == .failed(.refused(code: "busy", message: "too many follow")))
    }

    // MARK: - The field

    @Test func aStructuredSendWithNoAnswerStaysACommand() {
        var field = MessageField("go on")
        #expect(field.begin(structured: true) == "go on")
        field.end(.unsure)
        // Never "type it again": only the owner sends it once more, through etd.
        #expect(field.unsent == MessageField.Unsent(text: "go on", unsure: true, structured: true))
        #expect(field.text == "go on")
        #expect(field.beginAgain()?.structured == true)
        field.end(.sent)
        #expect(field.unsent == nil)
        #expect(field.text == "")
    }

    @Test func aRejectedCommandKeepsTheDraftAndIsNotInDoubt() {
        var field = MessageField("use main")
        _ = field.begin(structured: true)
        field.text = "use main, and"
        field.end(.notSent)
        #expect(field.unsent == MessageField.Unsent(text: "use main", unsure: false, structured: true))
        // What the owner typed meanwhile stays.
        #expect(field.text == "use main, and")
    }

    @Test func aTerminalSendIsNotStructured() {
        var field = MessageField("ls")
        _ = field.begin()
        field.end(.unsure)
        #expect(field.unsent?.structured == false)
    }

    // MARK: - The outbox

    @Test func twoQueuedPromptsThenStopDropsThem() {
        var box = LiveOutbox()
        box.add(id: "a", instance: "i1", generation: 1, action: .followUp, text: "then lint")
        box.add(id: "b", instance: "i1", generation: 1, action: .followUp, text: "then push")
        box.take(.answered(Live.Command(id: "a", kind: "follow_up", state: "queued")), for: "a")
        box.take(.answered(Live.Command(id: "b", kind: "follow_up", state: "queued")), for: "b")
        #expect(box.queued == 2)
        box.follow(snapshot("idle", commands: [Live.Command(id: "a", kind: "follow_up", state: "dropped"),
                                               Live.Command(id: "b", kind: "follow_up", state: "dropped")]))
        #expect(box.items.map(\.status) == [.dropped, .dropped])
        #expect(box.queued == 0)
    }

    @Test func finishedAndAborted() {
        var box = LiveOutbox()
        box.add(id: "a", instance: "i1", generation: 1, action: .prompt, text: "go")
        box.take(.answered(Live.Command(id: "a", kind: "prompt", state: "started")), for: "a")
        #expect(box.items[0].status == .submitted)
        box.follow(snapshot("idle", commands: [Live.Command(id: "a", kind: "prompt", state: "done", aborted: true)]))
        #expect(box.items[0].status == .finished(aborted: true))
        // Shown for a minute, then gone.
        #expect(box.shown(now: .now.addingTimeInterval(30)).count == 1)
        #expect(box.shown(now: .now.addingTimeInterval(90)).isEmpty)
    }

    @Test func aSendingCommandIsNotTouchedByTheFeed() {
        var box = LiveOutbox()
        box.add(id: "a", instance: "i1", generation: 1, action: .steer, text: "use main")
        box.follow(snapshot("busy", generation: 2))
        #expect(box.items[0].status == .sending)
    }

    @Test func anotherConversationOrInstanceLeavesOpenOnesUncertain() {
        var box = LiveOutbox()
        box.add(id: "a", instance: "i1", generation: 1, action: .followUp, text: "next")
        box.take(.answered(Live.Command(id: "a", kind: "follow_up", state: "queued")), for: "a")
        // A new Pi under the same session name.
        box.follow(snapshot("idle", instance: "i2"))
        guard case .uncertain = box.items[0].status else { Issue.record("still \(box.items[0].status)"); return }
    }

    @Test func rejectedSaysWhy() {
        #expect(LiveOutbox.status(Live.Command(id: "a", kind: "prompt", state: "refused", why: "busy"))
            == .rejected("It works now. Steer or queue the message instead."))
    }

    // MARK: - No doubled bubble

    @Test func theLiveReplyGoesOnceTheTranscriptHasIt() {
        let writing = snapshot("busy", text: Live.Text(id: 3, text: "The tests pass. ", done: false))
        #expect(writing.liveReply(entries: [], lastReply: nil)?.id == 3)
        let done = snapshot("idle", text: Live.Text(id: 3, text: "The tests are green.", done: true, entry: "c3d4"))
        #expect(done.liveReply(entries: ["c3d4"], lastReply: nil) == nil)
        // A replayed snapshot of the same reply: still none.
        #expect(done.liveReply(entries: ["a", "c3d4"], lastReply: "The tests are green.") == nil)
        // Done with no entry yet, already the transcript's last reply.
        let noEntry = snapshot("idle", text: Live.Text(id: 4, text: "Done.", done: true))
        #expect(noEntry.liveReply(entries: [], lastReply: "All of it. Done.") == nil)
        #expect(noEntry.liveReply(entries: [], lastReply: "Before.")?.id == 4)
    }

    @Test func aWithheldSessionShowsNoText() {
        let withheld = snapshot("busy", text: Live.Text(id: 1, text: "secret", done: false), withheld: true)
        #expect(withheld.liveReply(entries: [], lastReply: nil) == nil)
    }

    // MARK: - Questions

    @Test func checkBeforeAnswering() {
        let ask = LiveAsk(machine: "trigkey", instance: "i1", question: question)
        #expect(ask.check(snapshot("waiting", questions: [question])) == nil)
        // Answered on the Mac meanwhile: stale here, and nothing is sent.
        #expect(ask.check(snapshot("busy"), closed: [Live.Closed(id: "q1", how: "answered")])
            == .stale("Answered, on another device or in the terminal."))
        #expect(ask.check(snapshot("waiting", instance: "i2", questions: [question])) == .stale("The agent has ended."))
        #expect(ask.check(nil) == .stale("The agent has ended."))
    }

    @Test func twoDevicesAnswerAndOneWins() {
        let won = LiveAsk.state(after: .answered(Live.Command(id: "c", kind: "answer", state: "done")), choice: 1)
        #expect(won == .answered(1))
        let lost = LiveAsk.state(after: .answered(Live.Command(id: "c", kind: "answer", state: "refused", why: "answered")), choice: 0)
        #expect(lost == .stale("Someone answered first, on another device or in the terminal."))
        #expect(LiveAsk.state(after: .uncertain("cut off"), choice: 0) == .uncertain(0, "cut off"))
    }

    @Test func expiredQuestionIsStaleNeverYes() {
        let open = snapshot("waiting", questions: [question])
        let asks = open.asks(after: [])
        #expect(asks.map(\.state) == [.open])
        let later = snapshot("busy").asks(after: asks, closed: [Live.Closed(id: "q1", how: "expired")])
        #expect(later.map(\.state) == [.stale("Expired. No answer was given.")])
        // A disconnect is no answer either.
        let gone = snapshot("busy").asks(after: asks, closed: [Live.Closed(id: "q1", how: "disconnected")])
        #expect(gone.map(\.state) == [.stale("The agent disconnected. No answer was given.")])
    }

    @Test func aNameUsedAgainIsAnotherAgent() {
        let asks = snapshot("waiting", questions: [question]).asks(after: [])
        // Same question id, another process under the same session name.
        let again = snapshot("waiting", instance: "i2", questions: [question]).asks(after: asks)
        #expect(again.count == 2)
        #expect(again[0].instance == "i2" && again[0].state == .open)
        #expect(again[1].instance == "i1" && again[1].state != .open)
    }

    @Test func anAnswerKeepsItsStateWhileOpen() {
        var asks = snapshot("waiting", questions: [question]).asks(after: [])
        asks[0].state = .answering(1)
        #expect(snapshot("waiting", questions: [question]).asks(after: asks)[0].state == .answering(1))
    }

    @Test func whoAsks() {
        #expect(question.asker == "The model asks you")
        var other = question
        other.origin = "deploy"
        #expect(other.asker == "The extension “deploy” asks you")
    }
}
