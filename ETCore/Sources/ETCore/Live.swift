import Foundation

/// What an agent in a manymux session, or a managed one without a terminal,
/// does now, and the owner's commands to it (et-ios plans/011 and 012; etd
/// plans/006 and 007, docs/PROTOCOL.md "Live sessions"). This
/// mirrors et-link's live types, so ETCore and its tests need no EtLink: the
/// app's adapter (EtLinkLive.swift) copies them in, the tests read etd's
/// live.json. None of it is written to a file: live text is only in memory,
/// and the Logbook keeps what stays.
public enum Live {
    /// What a device can send, as `can` names it.
    public enum Action: String, Equatable, Hashable, Sendable {
        case prompt, steer
        case followUp = "follow_up"
        case stop, answer
        /// The next ones only in a managed session (plans/012).
        case answerText = "answer_text"
        case dismiss
        case setModel = "set_model"
        case setThinking = "set_thinking"
        case fork, close
    }

    /// A running agent that reports what it does (`Agents`' `live`).
    public struct Session: Equatable, Hashable, Sendable {
        /// This process as this etd knows it: another one after a restart of
        /// either, also in a manymux session of the same name.
        public var instance: String
        /// Goes up when the agent goes on with another conversation.
        public var generation: UInt64
        /// The profile id: "pi".
        public var agent: String
        public var pid: UInt32
        public var mmSession: String
        /// The conversation, as the Logbook names it.
        public var sessionId: String
        /// "idle", "busy", "waiting" (for the owner) or "detached".
        public var state: String
        /// What this device can send. Empty: it can only look.
        public var can: [String]
        /// Not recorded: none of its text is sent.
        public var withheld: Bool
        /// etd started it and it has no terminal: its name, "managed/…",
        /// which the Logbook has as its manymux session. `mmSession` is empty
        /// then. nil: an agent in a manymux session.
        public var managed: String?

        public init(instance: String, generation: UInt64, agent: String, pid: UInt32 = 0, mmSession: String, sessionId: String,
                    state: String, can: [String], withheld: Bool = false, managed: String? = nil) {
            self.instance = instance
            self.generation = generation
            self.agent = agent
            self.pid = pid
            self.mmSession = mmSession
            self.sessionId = sessionId
            self.state = state
            self.can = can
            self.withheld = withheld
            self.managed = managed
        }

        public func can(_ action: Action) -> Bool { can.contains(action.rawValue) }

        /// Its name in the app: the manymux session's, or the managed one's.
        public var name: String { managed ?? mmSession }
    }

    /// The reply that the agent writes now, or wrote last in this run.
    public struct Text: Equatable, Sendable {
        public var id: UInt64
        public var text: String
        /// Bytes before `text` that are left out.
        public var skipped: UInt64
        public var done: Bool
        /// The transcript's entry with this message, once there is one.
        public var entry: String?

        public init(id: UInt64, text: String, skipped: UInt64 = 0, done: Bool, entry: String? = nil) {
            self.id = id
            self.text = text
            self.skipped = skipped
            self.done = done
            self.entry = entry
        }
    }

    /// A tool call of this run, without its output.
    public struct Tool: Equatable, Identifiable, Sendable {
        public var id: String
        public var name: String
        /// The command or the file.
        public var title: String?
        /// "running", "done", "failed" or "unknown".
        public var state: String
        /// Lines of output so far.
        public var lines: UInt64
        /// By the machine's clock.
        public var started: Date
        public var ended: Date?

        public init(id: String, name: String, title: String? = nil, state: String, lines: UInt64 = 0, started: Date, ended: Date? = nil) {
            self.id = id
            self.name = name
            self.title = title
            self.state = state
            self.lines = lines
            self.started = started
            self.ended = ended
        }

        public var running: Bool { state == "running" }
    }

    /// A question of the agent's side for the owner (not `Answer`'s, which is
    /// read from the end of a reply, and not the Board's Confirm).
    public struct Question: Equatable, Identifiable, Sendable {
        public var id: String
        /// "ask_owner" (the model), or an extension's name.
        public var origin: String
        public var title: String
        public var text: String?
        public var choices: [String]
        /// It asks for a text (a managed session's `input` or `editor`).
        public var input: Input?
        /// By the machine's clock. No answer after it.
        public var expires: Date

        public init(id: String, origin: String, title: String, text: String? = nil, choices: [String], input: Input? = nil,
                    expires: Date) {
            self.id = id
            self.origin = origin
            self.title = title
            self.text = text
            self.choices = choices
            self.input = input
            self.expires = expires
        }

        /// Who asks, in words.
        public var asker: String {
            origin == "ask_owner" ? "The model asks you" : "The extension “\(origin)” asks you"
        }
    }

    /// The text a question asks for.
    public struct Input: Equatable, Sendable {
        public var placeholder: String?
        /// What is in the field at first.
        public var prefill: String?
        /// More than one line.
        public var lines: Bool

        public init(placeholder: String? = nil, prefill: String? = nil, lines: Bool = false) {
            self.placeholder = placeholder
            self.prefill = prefill
            self.lines = lines
        }
    }

    /// A model that a managed agent can use now. Nothing of what it costs:
    /// etd does not know.
    public struct Model: Equatable, Identifiable, Hashable, Sendable {
        /// "<provider>/<model>", as `Snapshot.model`.
        public var id: String
        public var name: String
        public var provider: String
        public var window: UInt64?

        public init(id: String, name: String, provider: String, window: UInt64? = nil) {
            self.id = id
            self.name = name
            self.provider = provider
            self.window = window
        }
    }

    /// A message of the owner before which a fork can begin.
    public struct ForkPoint: Equatable, Sendable {
        /// The transcript's entry.
        public var entry: String
        /// Its start, on one line.
        public var text: String

        public init(entry: String, text: String) {
            self.entry = entry
            self.text = text
        }
    }

    /// Tokens of the whole conversation, as the agent counts them: no limit
    /// of an account.
    public struct Total: Equatable, Sendable {
        public var input: UInt64
        public var output: UInt64
        public var cacheRead: UInt64
        public var cacheWrite: UInt64

        public init(input: UInt64, output: UInt64, cacheRead: UInt64 = 0, cacheWrite: UInt64 = 0) {
            self.input = input
            self.output = output
            self.cacheRead = cacheRead
            self.cacheWrite = cacheWrite
        }
    }

    /// Something the agent's side says that asks for nothing.
    public struct Notice: Equatable, Sendable {
        /// "info", "warning" or "error".
        public var level: String
        public var text: String
        public var at: Date

        public init(level: String, text: String, at: Date) {
            self.level = level
            self.text = text
            self.at = at
        }
    }

    /// Where a forked conversation comes from.
    public struct Source: Equatable, Hashable, Sendable {
        public var sessionId: String
        /// The owner's message before which it left the source; nil: all of
        /// it.
        public var entry: String?
        /// The entry of the source's branch that was selected then.
        public var leaf: String?

        public init(sessionId: String, entry: String? = nil, leaf: String? = nil) {
            self.sessionId = sessionId
            self.entry = entry
            self.leaf = leaf
        }
    }

    /// How one command stands (any device's, without its text).
    public struct Command: Equatable, Sendable {
        public var id: String
        /// The device that sent it.
        public var by: String
        /// As `Session.can` names it.
        public var kind: String
        /// "refused", "sent", "queued", "started", "done", "dropped" or
        /// "unknown".
        public var state: String
        public var why: String?
        public var aborted: Bool
        public var at: Date

        public init(id: String, by: String = "", kind: String, state: String, why: String? = nil, aborted: Bool = false,
                    at: Date = .distantPast) {
            self.id = id
            self.by = by
            self.kind = kind
            self.state = state
            self.why = why
            self.aborted = aborted
            self.at = at
        }
    }

    /// All that is known of a live session now.
    public struct Snapshot: Equatable, Sendable {
        public var machine: String
        public var session: Session
        public var cwd: String
        /// The last run was stopped.
        public var aborted: Bool
        /// The last run ended with this error.
        public var failed: String?
        /// This conversation is a fork of that one.
        public var source: Source?
        public var leaf: String?
        public var model: String?
        /// Tokens in its context, and how many go in.
        public var context: UInt64?
        public var window: UInt64?
        /// Messages wait in the agent's own queue.
        public var pending: Bool
        /// A dialog that only the terminal can answer.
        public var dialog: String?
        public var text: Text?
        public var tools: [Tool]
        public var questions: [Question]
        /// The last commands of every device.
        public var commands: [Command]
        /// The thinking level, and those that the model has.
        public var thinking: String?
        public var levels: [String]
        /// The rest only in a managed session: the models it can use now,
        /// where a fork can begin, its tokens, and its last notice.
        public var models: [Model]
        public var forks: [ForkPoint]
        public var total: Total?
        public var notice: Notice?

        public init(machine: String, session: Session, cwd: String = "", aborted: Bool = false, failed: String? = nil,
                    source: Source? = nil, leaf: String? = nil,
                    model: String? = nil, context: UInt64? = nil, window: UInt64? = nil, pending: Bool = false,
                    dialog: String? = nil, text: Text? = nil, tools: [Tool] = [], questions: [Question] = [],
                    commands: [Command] = [], thinking: String? = nil, levels: [String] = [], models: [Model] = [],
                    forks: [ForkPoint] = [], total: Total? = nil, notice: Notice? = nil) {
            self.machine = machine
            self.session = session
            self.cwd = cwd
            self.aborted = aborted
            self.failed = failed
            self.source = source
            self.leaf = leaf
            self.model = model
            self.context = context
            self.window = window
            self.pending = pending
            self.dialog = dialog
            self.text = text
            self.tools = tools
            self.questions = questions
            self.commands = commands
            self.thinking = thinking
            self.levels = levels
            self.models = models
            self.forks = forks
            self.total = total
            self.notice = notice
        }
    }

    /// A question that is not open any more: "answered", or no answer:
    /// "expired", "cancelled", "disconnected".
    public struct Closed: Equatable, Sendable {
        public var id: String
        public var how: String

        public init(id: String, how: String) {
            self.id = id
            self.how = how
        }
    }

    /// The state after one step of a feed.
    public struct Update: Equatable, Sendable {
        public var snapshot: Snapshot
        /// Closed in this step. After a gap not all: one that `snapshot` does
        /// not have is closed.
        public var closed: [Closed]
        /// A new start (the first, after a gap, another conversation).
        public var fresh: Bool

        public init(snapshot: Snapshot, closed: [Closed] = [], fresh: Bool) {
            self.snapshot = snapshot
            self.closed = closed
            self.fresh = fresh
        }
    }

    /// What to send (et-link's `LiveCommand`).
    public enum Order: Equatable, Sendable {
        /// Starts a run. Only while it is idle.
        case prompt(String)
        /// At its next step. Only while it is busy.
        case steer(String)
        /// When it is done. Only while it is busy.
        case followUp(String)
        case stop
        /// `choice`: the place in the question's choices, from 0.
        case answer(question: String, choice: Int)
        /// The next ones only in a managed session. For a question with
        /// `input`.
        case answerText(question: String, text: String)
        /// Closes a question with no answer.
        case dismiss(question: String)
        /// One of `Snapshot.models`, for this session only. Only while idle,
        /// as the next two.
        case setModel(String)
        case setThinking(String)
        /// Goes on in a copy of the conversation: before that message of
        /// `Snapshot.forks`; nil: all of it. The files stay as they are.
        case fork(entry: String?)
        /// Ends the session, and what it does now.
        case close

        public var action: Action {
            switch self {
            case .prompt: .prompt
            case .steer: .steer
            case .followUp: .followUp
            case .stop: .stop
            case .answer: .answer
            case .answerText: .answerText
            case .dismiss: .dismiss
            case .setModel: .setModel
            case .setThinking: .setThinking
            case .fork: .fork
            case .close: .close
            }
        }

        /// The owner's words in it, which the outbox shows.
        public var text: String? {
            switch self {
            case .prompt(let text), .steer(let text), .followUp(let text), .answerText(_, let text): text
            case .stop, .answer, .dismiss, .setModel, .setThinking, .fork, .close: nil
            }
        }
    }

    /// Why a live request has no answer (et-link's `LiveError`).
    public enum Failure: Error, Equatable, Sendable {
        /// The etd there is too old, or speaks another version.
        case unsupported(String)
        /// No such instance now: it ended, or etd started again.
        case gone(String)
        /// etd does not do it ("busy", "bad_request").
        case refused(code: String, message: String)
        /// No answer. After a command: it may have arrived.
        case link(String)

        public var message: String {
            switch self {
            case .unsupported(let m), .gone(let m), .link(let m): m
            case .refused(_, let m): m
            }
        }
    }
}

// MARK: - What the page offers (plans/011 §2)

extension Live.Snapshot {
    /// A run is under way, also while the model waits for its own question
    /// (`ask_owner` is a tool that runs).
    public var working: Bool {
        switch session.state {
        case "busy": true
        case "waiting":
            tools.contains(where: \.running) || text?.done == false
                || commands.contains { $0.state == "started" && ["prompt", "steer", "follow_up"].contains($0.kind) }
        default: false
        }
    }

    /// What the message field does with this session.
    public enum Offer: Equatable, Sendable {
        /// Nothing goes to it from here: why, in words.
        case none(String)
        /// It is idle: Send starts a run.
        case send
        /// It works: the owner says when the words reach it.
        case busy(steer: Bool, queue: Bool)
    }

    public var offer: Offer {
        let session = session
        if session.can.isEmpty { return .none("View only: this device can watch, not send.") }
        if session.state == "detached" {
            return .none(session.managed == nil ? "etd hears nothing from it now. Open the terminal to type to it." : "etd hears nothing from it now.")
        }
        if working {
            let steer = session.can(.steer), queue = session.can(.followUp)
            return steer || queue ? .busy(steer: steer, queue: queue) : .none("It works. Send when it is done.")
        }
        return session.can(.prompt) ? .send : .none("It takes no new message from this device.")
    }

    /// Stop is there: it works, and this device may stop it.
    public var stops: Bool { session.can(.stop) && working }

    /// What Stop does to what waits.
    public var stopNote: String {
        guard pending else { return "Stop ends the current run." }
        return session.managed == nil
            ? "Stop ends the current run. What waits in its queue is not sent: it goes back into the editor of its terminal."
            : "Stop ends the current run and closes its dialogs. What waits in its queue is dropped, unsent."
    }

    /// "52k of 200k tokens (26%)".
    public var contextLabel: String? {
        guard let context else { return nil }
        guard let window, window > 0 else { return "\(Live.tokens(context)) tokens" }
        return "\(Live.tokens(context)) of \(Live.tokens(window)) tokens (\(Int((Double(context) / Double(window) * 100).rounded()))%)"
    }

    /// The tools that run now, the newest last.
    public var running: [Live.Tool] { tools.filter(\.running) }

    /// Without words: its state and numbers only, as etd sends a session that
    /// is not recorded (Do not record on this device), and as etd's
    /// `set_open` (crates/etd/src/live/session.rs) leaves one when it hears
    /// of it: no reply, tools, questions, fork excerpts or notice, and no last
    /// error. One that etd withheld already keeps etd's own word of a
    /// failure ("error"). Commands (etd sends no text of them), the model,
    /// the numbers and a dialog's name stay. Here, not in LiveDesk, so the
    /// adapter suite runs the app's own rule (Board #402, #396).
    public mutating func withhold() {
        if !session.withheld { failed = nil }
        session.withheld = true
        text = nil
        tools = []
        questions = []
        forks = []
        notice = nil
    }

    /// The reply as the page shows it live: not once the transcript has it,
    /// by its entry or, with none yet, as the last reply there (no doubled
    /// bubble, also after a replay). nil: nothing to show.
    public func liveReply(entries: Set<String>, lastReply: String?) -> Live.Text? {
        guard !session.withheld, let text, !text.text.isEmpty else { return nil }
        if let entry = text.entry, entries.contains(entry) { return nil }
        if text.done, let lastReply, lastReply.hasSuffix(text.text.trimmingCharacters(in: .whitespacesAndNewlines)) { return nil }
        return text
    }
}

extension Live {
    /// "52k", "1.2M".
    public static func tokens(_ count: UInt64) -> String {
        switch count {
        case ..<1000: "\(count)"
        case ..<1_000_000: "\(Int((Double(count) / 1000).rounded()))k"
        default: String(format: "%.1fM", Double(count) / 1_000_000)
        }
    }

    /// The words of the two buttons while it works.
    public static let steerNote = "Steer: it gets this before its next model call, after the tools that run now."
    public static let queueNote = "Queue next: it gets this when the current work is done."
}

// MARK: - Sending (plans/011 §2)

extension Live {
    /// What came of one command.
    public enum Sent: Equatable, Sendable {
        /// etd answered: how it stands.
        case answered(Command)
        /// Nothing was given to the agent.
        case failed(Failure)
        /// No answer, or it may have arrived after one: nobody knows. It is
        /// never sent again by itself, and never typed into the terminal.
        case uncertain(String)
    }

    /// Sends a command once at most: after no answer, asks again with the
    /// same id and `again`, `tries` times in all. `call` gets `again`. Runs
    /// on the caller's actor.
    public static func deliver(tries: Int = 3, isolation: isolated (any Actor)? = #isolation, pause: (Int) async -> Void,
                               _ call: (_ again: Bool) async throws -> Command) async -> Sent {
        var again = false
        var last = "No answer"
        for attempt in 0..<max(1, tries) {
            do {
                return .answered(try await call(again))
            } catch let failure as Failure {
                switch failure {
                case .link(let message):
                    last = message
                default:
                    // An earlier try can have arrived before this answer.
                    return again ? .uncertain(failure.message) : .failed(failure)
                }
            } catch {
                last = String(describing: error)
            }
            again = true
            if attempt < tries - 1 { await pause(attempt) }
        }
        return .uncertain(last)
    }
}

/// This device's commands to one page's session, with their text, from the
/// tap until they are done (plans/011 §2). Only in memory.
public struct LiveOutbox: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// On its way; no answer yet.
        case sending
        /// The agent has it ("sent", "started"): not done yet.
        case submitted
        /// It waits in the agent's queue.
        case queued
        /// Nothing was given to the agent: why.
        case rejected(String)
        /// It may have arrived: nobody knows.
        case uncertain(String)
        /// Its run ended; `aborted`: it was stopped.
        case finished(aborted: Bool)
        /// The agent took it out of its queue unsaid: it is in the editor of
        /// the terminal.
        case dropped

        /// It changes no more.
        public var isFinal: Bool {
            switch self {
            case .rejected, .finished, .dropped: true
            default: false
            }
        }
    }

    public struct Item: Equatable, Identifiable, Sendable {
        /// The command's id.
        public let id: String
        public let instance: String
        public let generation: UInt64
        public let action: Live.Action
        public let text: String?
        public var status: Status
        public var changed: Date
    }

    public private(set) var items: [Item] = []

    public init() {}

    public mutating func add(id: String, instance: String, generation: UInt64, action: Live.Action, text: String?, now: Date = .now) {
        items.append(Item(id: id, instance: instance, generation: generation, action: action, text: text, status: .sending, changed: now))
        // The last ones are enough.
        if items.count > 16 { items.removeFirst(items.count - 16) }
    }

    public mutating func set(_ id: String, _ status: Status, now: Date = .now) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].status != status else { return }
        items[i].status = status
        items[i].changed = now
    }

    public mutating func take(_ sent: Live.Sent, for id: String, now: Date = .now) {
        switch sent {
        case .answered(let command): set(id, Self.status(command), now: now)
        case .failed(let failure): set(id, .rejected(failure.message), now: now)
        case .uncertain(let why): set(id, .uncertain(why), now: now)
        }
    }

    /// The feed's word on each command. Open ones of another instance or an
    /// older conversation get no later word: nobody knows.
    public mutating func follow(_ snapshot: Live.Snapshot, now: Date = .now) {
        let said = Dictionary(snapshot.commands.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        for i in items.indices where !items[i].status.isFinal && items[i].status != .sending {
            let item = items[i]
            if item.instance != snapshot.session.instance || item.generation < snapshot.session.generation {
                if case .uncertain = item.status { continue }
                set(item.id, .uncertain("The session went on with another conversation"), now: now)
            } else if let command = said[item.id] {
                set(item.id, Self.status(command), now: now)
            }
        }
    }

    /// What the page shows: what is under way, and what ended in the last
    /// minute.
    public func shown(now: Date = .now) -> [Item] {
        items.filter { !$0.status.isFinal || now.timeIntervalSince($0.changed) < 60 }
    }

    /// Waits in the agent's queue, from this device.
    public var queued: Int { items.filter { $0.status == .queued }.count }

    public static func status(_ command: Live.Command) -> Status {
        switch command.state {
        case "refused": .rejected(Live.refusal(command.why))
        case "sent", "started": .submitted
        case "queued": .queued
        case "done": .finished(aborted: command.aborted)
        case "dropped": .dropped
        default: .uncertain(command.why.map { "Last known: \($0)" } ?? "Nobody can say if it arrived")
        }
    }
}

extension Live {
    /// etd's `why` of a refused command, in words.
    public static func refusal(_ why: String?) -> String {
        switch why {
        case "read_only": "This device can only watch."
        case "busy": "It works now. Steer or queue the message instead."
        case "idle": "It is idle now. Send the message instead."
        case "compacting": "It compacts its conversation now. Try again in a moment."
        case "detached": "etd hears nothing from it now."
        case "no_session": "Its terminal session has ended."
        case "unsupported": "It cannot do that."
        case "empty": "The message is empty."
        case "too_long": "The message is too long (32 KB at most)."
        case "stale", "gone": "The session went on with another conversation. Check where it is, then send again."
        case "full": "Too many messages wait. Try again later."
        case "no_question": "That question is not open any more."
        case "expired": "That question has expired."
        case "answered": "Someone answered first, on another device or in the terminal."
        case "bad_choice": "That choice is not one of the question's."
        case "withheld": "The session is not recorded, so it takes no answer from here."
        case "no_model": "Pi does not offer that model now. Nothing changed."
        case "no_level": "That model has no such thinking level. Nothing changed."
        case "no_entry": "That message is not on the branch Pi is at now. Nothing was forked."
        case "cancelled": "Pi cancelled it. Nothing changed."
        case let why?: "Refused: \(why)."
        case nil: "Refused."
        }
    }

    /// A question that closed, in words.
    public static func closed(_ how: String) -> String {
        switch how {
        case "answered": "Answered, on another device or in the terminal."
        case "expired": "Expired. No answer was given."
        case "cancelled": "The agent took the question back. No answer was given."
        case "disconnected": "The agent disconnected. No answer was given."
        default: "Closed. No answer was given."
        }
    }
}

// MARK: - Questions (plans/011 §3)

/// An agent's question as a card shows it: open, being answered, or over.
public struct LiveAsk: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case open
        /// Checked and sent: this choice.
        case answering(Int)
        /// This device's answer was taken.
        case answered(Int)
        /// Over without this device's answer: why, in words.
        case stale(String)
        /// Its answer may have arrived; nobody knows.
        case uncertain(Int, String)
    }

    public let machine: String
    public let instance: String
    public let question: Live.Question
    public var state: State {
        didSet { if over == nil, Self.ends(state) { over = .now } }
    }
    /// When it was over for this device: a card shows that for a minute.
    public private(set) var over: Date?

    public init(machine: String, instance: String, question: Live.Question, state: State = .open) {
        self.machine = machine
        self.instance = instance
        self.question = question
        self.state = state
        if Self.ends(state) { over = .now }
    }

    private static func ends(_ state: State) -> Bool {
        switch state {
        case .answered, .stale: true
        case .open, .answering, .uncertain: false
        }
    }

    /// Shown on a card: open, under way, or over in the last minute.
    public func shows(now: Date = .now) -> Bool { over.map { now.timeIntervalSince($0) < 60 } ?? true }

    public var id: String { machine + "/" + instance + "/" + question.id }

    /// It takes a tap now.
    public var isOpen: Bool { state == .open }

    /// Before an answer goes: the session as it is now. A question it does
    /// not have any more is stale on this device too; nothing is sent.
    public func check(_ now: Live.Snapshot?, closed: [Live.Closed] = []) -> State? {
        guard let now, now.session.instance == instance else { return .stale("The agent has ended.") }
        if now.questions.contains(where: { $0.id == question.id }) { return nil }
        return .stale(Live.closed(closed.first { $0.id == question.id }?.how ?? ""))
    }

    /// What came of the answer `choice`.
    public static func state(after sent: Live.Sent, choice: Int) -> State {
        switch sent {
        case .answered(let command):
            switch command.state {
            case "done", "started", "sent", "queued": .answered(choice)
            case "refused": .stale(Live.refusal(command.why))
            default: .uncertain(choice, "Nobody can say if your answer arrived.")
            }
        case .failed(let failure): .stale(failure.message)
        case .uncertain(let why): .uncertain(choice, why)
        }
    }
}

extension Live.Snapshot {
    /// Its questions as cards: what this device knows of each kept, closed
    /// ones stale. `known`: the cards of before.
    public func asks(after known: [LiveAsk], closed: [Live.Closed] = []) -> [LiveAsk] {
        let open = questions.map { question in
            known.first { $0.instance == session.instance && $0.question.id == question.id }
                ?? LiveAsk(machine: machine, instance: session.instance, question: question)
        }
        let ids = Set(questions.map(\.id))
        let gone = known.filter { !ids.contains($0.question.id) || $0.instance != session.instance }.map { ask -> LiveAsk in
            var ask = ask
            switch ask.state {
            case .answered, .stale: break
            case .open, .answering, .uncertain:
                ask.state = .stale(Live.closed(closed.first { $0.id == ask.question.id }?.how ?? ""))
            }
            return ask
        }
        return open + gone.filter { $0.shows() }
    }
}

// MARK: - The JSON (etd's live.json, for the tests)

extension Live.Snapshot: Decodable {
    private enum Keys: String, CodingKey {
        case machine, instance, generation, agent, pid, cwd, can, withheld, view, managed, source
        case sessionId = "session_id"
    }

    private struct View: Decodable {
        let status: String
        let aborted: Bool
        let failed: String?
        let mm_session: String
        let leaf: String?
        let model: String?
        let context: UInt64?
        let window: UInt64?
        let pending: Bool
        let dialog: String?
        let text: Live.Text?
        let tools: [Live.Tool]
        let questions: [Live.Question]
        let commands: [Live.Command]
        let thinking: String?
        let levels: [String]?
        let models: [Live.Model]?
        let forks: [Live.ForkPoint]?
        let total: Live.Total?
        let notice: Live.Notice?
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let view = try c.decode(View.self, forKey: .view)
        // As et-proto's `View::state`.
        let waits = view.dialog != nil || !view.questions.isEmpty
        let state = waits && ["idle", "busy"].contains(view.status) ? "waiting" : view.status
        self.init(
            machine: try c.decode(String.self, forKey: .machine),
            session: Live.Session(instance: try c.decode(String.self, forKey: .instance),
                                  generation: try c.decode(UInt64.self, forKey: .generation),
                                  agent: try c.decode(String.self, forKey: .agent), pid: try c.decode(UInt32.self, forKey: .pid),
                                  mmSession: view.mm_session, sessionId: try c.decode(String.self, forKey: .sessionId),
                                  state: state, can: try c.decode([String].self, forKey: .can),
                                  withheld: try c.decode(Bool.self, forKey: .withheld),
                                  managed: try c.decodeIfPresent(String.self, forKey: .managed)),
            cwd: try c.decode(String.self, forKey: .cwd), aborted: view.aborted, failed: view.failed,
            source: try c.decodeIfPresent(Live.Source.self, forKey: .source), leaf: view.leaf, model: view.model,
            context: view.context, window: view.window, pending: view.pending, dialog: view.dialog, text: view.text,
            tools: view.tools, questions: view.questions, commands: view.commands, thinking: view.thinking,
            levels: view.levels ?? [], models: view.models ?? [], forks: view.forks ?? [], total: view.total, notice: view.notice)
    }
}

extension Live.Session: Decodable {
    private enum Keys: String, CodingKey {
        case instance, generation, agent, pid, state, can, withheld, managed
        case mmSession = "mm_session"
        case sessionId = "session_id"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(instance: try c.decode(String.self, forKey: .instance), generation: try c.decode(UInt64.self, forKey: .generation),
                  agent: try c.decode(String.self, forKey: .agent), pid: try c.decode(UInt32.self, forKey: .pid),
                  mmSession: try c.decode(String.self, forKey: .mmSession), sessionId: try c.decode(String.self, forKey: .sessionId),
                  state: try c.decode(String.self, forKey: .state), can: try c.decode([String].self, forKey: .can),
                  withheld: try c.decode(Bool.self, forKey: .withheld), managed: try c.decodeIfPresent(String.self, forKey: .managed))
    }
}

extension Live.Model: Decodable {}
extension Live.ForkPoint: Decodable {}
extension Live.Input: Decodable {}

extension Live.Total: Decodable {
    private enum Keys: String, CodingKey {
        case input, output
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(input: try c.decode(UInt64.self, forKey: .input), output: try c.decode(UInt64.self, forKey: .output),
                  cacheRead: try c.decode(UInt64.self, forKey: .cacheRead), cacheWrite: try c.decode(UInt64.self, forKey: .cacheWrite))
    }
}

extension Live.Notice: Decodable {
    private enum Keys: String, CodingKey { case level, text, at }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(level: try c.decode(String.self, forKey: .level), text: try c.decode(String.self, forKey: .text),
                  at: date(ms: try c.decode(UInt64.self, forKey: .at)))
    }
}

extension Live.Source: Decodable {
    private enum Keys: String, CodingKey {
        case entry, leaf
        case sessionId = "session_id"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(sessionId: try c.decode(String.self, forKey: .sessionId), entry: try c.decodeIfPresent(String.self, forKey: .entry),
                  leaf: try c.decodeIfPresent(String.self, forKey: .leaf))
    }
}

extension Live.Text: Decodable {}

private func date(ms: UInt64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

extension Live.Tool: Decodable {
    private enum Keys: String, CodingKey { case id, name, title, state, lines, started, ended }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(id: try c.decode(String.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  title: try c.decodeIfPresent(String.self, forKey: .title), state: try c.decode(String.self, forKey: .state),
                  lines: try c.decode(UInt64.self, forKey: .lines), started: date(ms: try c.decode(UInt64.self, forKey: .started)),
                  ended: try c.decodeIfPresent(UInt64.self, forKey: .ended).map(date(ms:)))
    }
}

extension Live.Question: Decodable {
    private enum Keys: String, CodingKey { case id, origin, title, text, choices, input, expires }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(id: try c.decode(String.self, forKey: .id), origin: try c.decode(String.self, forKey: .origin),
                  title: try c.decode(String.self, forKey: .title), text: try c.decodeIfPresent(String.self, forKey: .text),
                  choices: try c.decode([String].self, forKey: .choices), input: try c.decodeIfPresent(Live.Input.self, forKey: .input),
                  expires: date(ms: try c.decode(UInt64.self, forKey: .expires)))
    }
}

extension Live.Command: Decodable {
    private enum Keys: String, CodingKey {
        case id, by, kind, why, aborted, at
        case state = "is"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(id: try c.decode(String.self, forKey: .id), by: try c.decode(String.self, forKey: .by),
                  kind: try c.decode(String.self, forKey: .kind), state: try c.decode(String.self, forKey: .state),
                  why: try c.decodeIfPresent(String.self, forKey: .why), aborted: try c.decode(Bool.self, forKey: .aborted),
                  at: date(ms: try c.decode(UInt64.self, forKey: .at)))
    }
}
