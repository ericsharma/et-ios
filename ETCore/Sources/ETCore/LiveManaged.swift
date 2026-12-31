import Foundation

// Managed sessions (et-ios plans/012; etd plans/007, docs/PROTOCOL.md
// "Managed sessions"): a Pi that etd starts on the owner's tap, with no
// terminal. Its page is the same Read page; here is what it offers and says.

extension Live {
    /// Whether a machine can start agents without a terminal, and those it
    /// started (`Agents`' `live.managed`).
    public struct Managed: Equatable, Sendable {
        /// The profile id: "pi".
        public var agent: String
        /// A device can start one now.
        public var ready: Bool
        /// Why not: "off", "read_only", "not_installed", "agent_version",
        /// "no_extension".
        public var why: String?
        /// The newest first, also those that ended.
        public var sessions: [ManagedSession]

        public init(agent: String = "pi", ready: Bool, why: String? = nil, sessions: [ManagedSession] = []) {
            self.agent = agent
            self.ready = ready
            self.why = why
            self.sessions = sessions
        }

        /// Why no managed session starts on `machine`, in words; nil: one can.
        public func whyNot(on machine: String) -> String? {
            guard !ready else { return nil }
            return switch why {
            case "off": "Managed Pi is off on \(machine). Turn it on there with: etd agents managed on"
            case "read_only": "This device can only watch \(machine)."
            case "not_installed": "Pi is not installed on \(machine)."
            case "agent_version": "Managed Pi needs Pi 1.12 or a later 1.x on \(machine)."
            case "no_extension": "etd's Pi extension is missing on \(machine). Add it there with: etd agents setup pi --write"
            case let why?: "Managed Pi cannot start on \(machine) (\(why))."
            case nil: "Managed Pi cannot start on \(machine)."
            }
        }

        /// The conversation with this name, the newest.
        public func session(named name: String) -> ManagedSession? { sessions.first { $0.name == name } }

        /// The conversation `sessionId`.
        public func session(id sessionId: String) -> ManagedSession? { sessions.first { $0.sessionId == sessionId } }

        /// The forks of `sessionId`, the newest first.
        public func forks(of sessionId: String) -> [ManagedSession] { sessions.filter { $0.source?.sessionId == sessionId } }
    }

    /// One conversation of a managed session.
    public struct ManagedSession: Equatable, Identifiable, Sendable {
        /// "managed/" and 8 hex digits: the Logbook's manymux session.
        public var name: String
        public var sessionId: String
        public var cwd: String
        public var source: Source?
        public var leaf: String?
        /// "running", or how it ended: "closed", "idle", "off", "forked",
        /// "interrupted", "crashed".
        public var state: String
        /// While it runs.
        public var instance: String?
        /// `Start.resume` takes it.
        public var resumable: Bool
        public var trustProject: Bool
        public var started: Date
        public var ended: Date?

        public init(name: String, sessionId: String, cwd: String, source: Source? = nil, leaf: String? = nil, state: String,
                    instance: String? = nil, resumable: Bool = false, trustProject: Bool = false, started: Date,
                    ended: Date? = nil) {
            self.name = name
            self.sessionId = sessionId
            self.cwd = cwd
            self.source = source
            self.leaf = leaf
            self.state = state
            self.instance = instance
            self.resumable = resumable
            self.trustProject = trustProject
            self.started = started
            self.ended = ended
        }

        public var id: String { sessionId }
        public var running: Bool { state == "running" }

        /// How it ended, in words; nil while it runs.
        public var endedNote: String? {
            switch state {
            case "running": nil
            case "closed": "Closed from a device."
            case "idle": "Ended after 24 hours with nothing to do."
            case "off": "Ended when managed Pi was turned off."
            case "forked": "It went on in a fork."
            case "interrupted": "Ended when etd stopped (an update or a restart). Nothing runs again by itself."
            case "crashed": "Pi stopped unexpectedly. Nothing runs again by itself."
            default: "Ended (\(state))."
            }
        }
    }

    /// What `RemoteHost.liveStart` starts: on the owner's tap only, never
    /// for a link, a restore or after a break.
    public struct Start: Equatable, Sendable {
        /// New for each tap. The same id again is the same start.
        public var id: String
        public var agent: String
        /// An absolute folder in the home folder there; nil with `resume`.
        public var cwd: String?
        /// "<provider>/<model>"; nil: the agent's own default.
        public var model: String?
        /// Load the project's own agent settings and extensions.
        public var trustProject: Bool
        /// The `sessionId` of a managed session that ended. Nothing is sent
        /// to it.
        public var resume: String?

        public init(id: String = UUID().uuidString, agent: String = "pi", cwd: String? = nil, model: String? = nil,
                    trustProject: Bool = false, resume: String? = nil) {
            self.id = id
            self.agent = agent
            self.cwd = cwd
            self.model = model
            self.trustProject = trustProject
            self.resume = resume
        }
    }

    /// A managed session's name: "managed/" and 8 lowercase hex digits. Only
    /// such a name may have a "/" in a link, and none has a terminal.
    public static func isManaged(_ name: String) -> Bool {
        guard name.hasPrefix("managed/") else { return false }
        let hex = name.dropFirst("managed/".count)
        return hex.count == 8 && hex.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// etd's `code` of a start that did not happen, in words.
    public static func startRefusal(_ code: String, machine: String) -> String {
        switch code {
        case "off": "Managed Pi is off on \(machine). Turn it on there with: etd agents managed on"
        case "read_only": "This device can only watch \(machine)."
        case "not_installed": "Pi is not installed on \(machine)."
        case "agent_version": "Managed Pi needs Pi 1.12 or a later 1.x on \(machine)."
        case "no_extension": "etd's Pi extension is missing on \(machine): etd agents setup pi --write"
        case "bad_folder": "That folder cannot be used: it must be a folder in the home folder of \(machine)."
        case "bad_model": "Pi on \(machine) does not have that model."
        case "no_session": "That conversation cannot be resumed: it has no file yet, or it is gone."
        case "running": "That conversation runs already, here or in a terminal. Open it instead."
        case "full": "8 managed sessions run on \(machine) already. Close one first."
        case "id_reused": "This start was used for another one. Nothing started: try again."
        case "gone": "etd on \(machine) restarted since this start. Nothing started again: look at Home first."
        case "failed": "Pi did not start on \(machine)."
        default: "Nothing started on \(machine) (\(code))."
        }
    }

    /// What came of a start.
    public enum Started: Equatable, Sendable {
        case started(Session)
        /// Nothing started: why, in words.
        case refused(String)
        /// No answer, also when asked again with the same id: it may run.
        /// Home shows it if it does; it is never started again by itself.
        case uncertain(String)
    }

    /// Starts once at most: after no answer asks again with the same id,
    /// `tries` times in all.
    public static func start(tries: Int = 3, machine: String, isolation: isolated (any Actor)? = #isolation,
                             pause: (Int) async -> Void, _ call: () async throws -> Session) async -> Started {
        var last = "No answer"
        for attempt in 0..<max(1, tries) {
            do {
                return .started(try await call())
            } catch let failure as Failure {
                switch failure {
                case .link(let message): last = message
                case .refused(let code, _): return .refused(startRefusal(code, machine: machine))
                case .unsupported(let message), .gone(let message): return .refused(message)
                }
            } catch {
                last = String(describing: error)
            }
            if attempt < tries - 1 { await pause(attempt) }
        }
        return .uncertain(last)
    }
}

// MARK: - Models, thinking and usage (plans/012 §2)

extension Live.Snapshot {
    /// The model it uses now, from the list where it is there.
    public var currentModel: Live.Model? {
        guard let model else { return nil }
        return models.first { $0.id == model }
    }

    /// The model, its level and the rest change only while it is idle, and
    /// only where Pi says it can.
    public var settles: Bool { !working && session.state != "detached" }

    /// It offers a choice of model now.
    public var choosesModel: Bool { session.can(.setModel) && settles && !models.isEmpty }

    /// It offers a thinking level now.
    public var choosesThinking: Bool { session.can(.setThinking) && settles && levels.count > 1 }

    /// "95k in · 4.2k out · 74k read from cache", as Pi counts this
    /// conversation; nil: not reported. Never an account's limit or a cost.
    public var totalLabel: String? {
        guard let total else { return nil }
        var parts = ["\(Live.tokens(total.input)) in", "\(Live.tokens(total.output)) out"]
        if total.cacheRead > 0 { parts.append("\(Live.tokens(total.cacheRead)) read from cache") }
        if total.cacheWrite > 0 { parts.append("\(Live.tokens(total.cacheWrite)) written to cache") }
        return parts.joined(separator: " · ")
    }

    /// What went wrong in the last run, for a card that offers a way on;
    /// nil: nothing. It never switches anything by itself.
    public var trouble: Live.Trouble? {
        guard !working else { return nil }
        if let failed, !failed.isEmpty {
            return Live.Trouble(text: "The last run failed: \(failed)", offersModels: choosesModel)
        }
        if let notice, notice.level == "error" {
            return Live.Trouble(text: notice.text, offersModels: choosesModel)
        }
        return nil
    }
}

extension Live {
    /// The last run's error, and whether another model can be chosen.
    public struct Trouble: Equatable, Sendable {
        public var text: String
        public var offersModels: Bool
    }

    /// Before a model changes: what changes, said to the owner, who
    /// confirms. Pi uses the login of that provider on the machine.
    public struct ModelChange: Equatable, Sendable {
        public var from: Model?
        public var to: Model
        public var machine: String

        public init(from: Model?, to: Model, machine: String) {
            self.from = from
            self.to = to
            self.machine = machine
        }

        /// The provider changes, so another login and another bill.
        public var providerChanges: Bool { from?.provider != to.provider }

        public var title: String { "Switch to \(to.name)?" }

        /// What the confirmation says. Nothing of a price: etd does not know
        /// one, so neither does the app.
        public var details: String {
            var lines: [String] = []
            if let from {
                lines.append(from.provider == to.provider
                             ? "Provider: \(to.provider), as now."
                             : "Provider: \(from.provider) → \(to.provider). Pi uses its login for \(to.provider) on \(machine), and that provider bills it.")
            } else {
                lines.append("Provider: \(to.provider). The model now is not in Pi's list, so E.T. cannot say if the provider changes.")
            }
            lines.append("Billing: unknown. etd does not report prices or account limits for Pi.")
            if let window = to.window { lines.append("Context: \(Live.tokens(window)) tokens.") }
            lines.append("For this conversation only, from its next message. The page shows the new model once Pi confirms it.")
            return lines.joined(separator: "\n")
        }
    }
}

// MARK: - Fork (plans/012 §3)

extension Live {
    /// What a fork from one of the owner's messages would do, before the
    /// owner says yes; or why there is none.
    public enum ForkPlan: Equatable, Sendable {
        case ready(ForkPreview)
        case unavailable(String)
    }

    /// The preview of a fork: what it takes along, and where it works.
    public struct ForkPreview: Equatable, Sendable {
        /// The entry it begins before.
        public var entry: String
        /// The message the fork leaves out, which the new draft has, to change
        /// and send by hand.
        public var draft: String
        /// The owner's messages before it, which the fork keeps, the first
        /// first; at most 3 of them.
        public var inherited: [String]
        /// All of the owner's messages before it.
        public var inheritedCount: Int
        /// The folder it works in, with its source.
        public var cwd: String
        /// The checkout's branch, when the Logbook knows it.
        public var branch: String?

        public init(entry: String, draft: String, inherited: [String], inheritedCount: Int, cwd: String, branch: String? = nil) {
            self.entry = entry
            self.draft = draft
            self.inherited = inherited
            self.inheritedCount = inheritedCount
            self.cwd = cwd
            self.branch = branch
        }

        /// What it shares and what it does not, in words.
        public var notes: [String] {
            let checkout = branch.map { "\(cwd), on \($0)" } ?? cwd
            return [
                inheritedCount == 0
                    ? "It starts with none of the conversation before this message."
                    : "It keeps the \(inheritedCount == 1 ? "message" : "\(inheritedCount) messages") before this one, and the replies to \(inheritedCount == 1 ? "it" : "them").",
                "It works in the same checkout: \(checkout). Files are not copied, and no edit is taken back.",
                "The original conversation stays as it is, and you can open it from the fork.",
                "This message goes into the field to change. Nothing is sent until you send it.",
            ]
        }
    }

    /// One of the owner's messages on the page: its entry and its words.
    public struct OwnerMessage: Equatable, Sendable {
        public var entry: String
        public var text: String

        public init(entry: String, text: String) {
            self.entry = entry
            self.text = text
        }
    }
}

extension Live.Snapshot {
    /// A fork that begins before the owner's message `entry`. `before`: the
    /// owner's messages on the page before it, in order. `pageLeaf`: the
    /// branch the page shows (nil: the last line's).
    public func forkPlan(at message: Live.OwnerMessage, before: [Live.OwnerMessage], pageLeaf: String?,
                         branch: String?) -> Live.ForkPlan {
        guard session.managed != nil else { return .unavailable("Only a managed Pi forks from the app.") }
        guard session.can(.fork) else { return .unavailable("Pi does not offer a fork here.") }
        if session.withheld { return .unavailable("This session is not recorded, so it is not forked.") }
        guard settles else { return .unavailable("It works now. Fork when it is idle.") }
        if let pageLeaf, let leaf, pageLeaf != leaf {
            return .unavailable("The page shows another branch than the one Pi is at. Open its branch first.")
        }
        guard forks.contains(where: { $0.entry == message.entry }) else {
            return .unavailable("That message is not on the branch Pi is at now.")
        }
        let kept = before.map(\.text)
        return .ready(Live.ForkPreview(entry: message.entry, draft: message.text, inherited: Array(kept.prefix(3)),
                                       inheritedCount: kept.count, cwd: cwd, branch: branch))
    }
}

// MARK: - A setting on its way (plans/012 §2)

/// A model, a level or a fork that this device asked for: the page shows it
/// as asked until Pi confirms it, and keeps showing what Pi says it is.
public struct LiveSetting: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case model(String)
        case thinking(String)
        case fork(entry: String?)
    }

    public enum Status: Equatable, Sendable {
        case asking
        /// Pi confirmed it.
        case done
        /// Nothing changed: why, in words.
        case refused(String)
        /// Nobody can say if it arrived; the page shows what Pi reports.
        case uncertain(String)
    }

    public let kind: Kind
    public var status: Status
    /// The conversation it was asked in. A fork is done only in another
    /// conversation whose source is this one at its entry (Board #395).
    public let from: String?
    /// etd said the command is done. A fork waits for its conversation too.
    private var commandDone = false

    public init(kind: Kind, from: String? = nil, status: Status = .asking) {
        self.kind = kind
        self.from = from
        self.status = status
    }

    /// What came of the command. Only while it is asked: a late or a
    /// repeated answer changes no word that came before.
    public mutating func take(_ sent: Live.Sent) {
        guard status == .asking else { return }
        switch sent {
        case .answered(let command):
            switch command.state {
            case "done":
                if case .fork = kind { commandDone = true } else { status = .done }
            case "refused", "dropped": status = .refused(Live.refusal(command.why))
            case "unknown": status = .uncertain(command.why.map { "Last known: \($0)" } ?? "Nobody can say if it arrived")
            // Sent or started: Pi's word comes in the feed.
            default: break
            }
        case .failed(let failure): status = .refused(failure.message)
        case .uncertain(let why): status = .uncertain(why)
        }
    }

    /// The feed's word: the last state of the command `id`, and for a fork
    /// the conversation that Pi went on in. Another device's fork changes
    /// the conversation too, with a command of its own: that is not this one.
    public mutating func follow(_ snapshot: Live.Snapshot, id: String) {
        if let command = snapshot.commands.first(where: { $0.id == id }) { take(.answered(command)) }
        guard status == .asking, commandDone, case .fork(let entry) = kind, let from, snapshot.session.sessionId != from,
              let source = snapshot.source, source.sessionId == from, source.entry == entry else { return }
        status = .done
    }

    /// No word of Pi will come: the session ended, or the wait did.
    public mutating func lose(_ why: String) {
        guard status == .asking else { return }
        status = .uncertain(why)
    }

    /// The words under the control while it is on its way, or after.
    public var note: String? {
        switch status {
        case .asking:
            switch kind {
            case .model(let id): "Asking Pi to switch to \(id)…"
            case .thinking(let level): "Asking Pi for thinking level \(level)…"
            case .fork: "Asking Pi to fork…"
            }
        case .done: nil
        case .refused(let why): why
        case .uncertain(let why): "Nobody can say if Pi got it (\(why)). The page shows what Pi reports."
        }
    }
}

/// The settings that this device asked for, by instance, each with its
/// command (Board #395): LiveDesk keeps them, and the tests run the same
/// transitions. One at a time in an instance, so a tap forks once.
public struct LiveSettings: Equatable, Sendable {
    private struct Asked: Equatable, Sendable {
        var id: String
        var setting: LiveSetting
    }

    private var asked: [String: Asked] = [:]

    public init() {}

    /// The setting of `instance`: while asked, and after until its note is
    /// read.
    public subscript(instance: String) -> LiveSetting? { asked[instance]?.setting }

    /// Asks for `kind` in `session` with the command `id`. nil: another one
    /// still waits for Pi's word there.
    public mutating func ask(_ kind: LiveSetting.Kind, in session: Live.Session, id: String) -> LiveSetting? {
        guard asked[session.instance]?.setting.status != .asking else { return nil }
        let setting = LiveSetting(kind: kind, from: session.sessionId)
        asked[session.instance] = Asked(id: id, setting: setting)
        return setting
    }

    /// etd's answer to the command `id`, with the feed's state now: what the
    /// setting is then. Gone meanwhile (the session ended): uncertain.
    public mutating func answered(_ sent: Live.Sent, id: String, kind: LiveSetting.Kind, instance: String,
                                  now: Live.Snapshot?) -> LiveSetting {
        guard var entry = asked[instance], entry.id == id else {
            var lost = LiveSetting(kind: kind)
            lost.lose(Self.ended)
            return lost
        }
        entry.setting.take(sent)
        if let now { entry.setting.follow(now, id: id) }
        asked[instance] = entry
        return entry.setting
    }

    /// The feed: the setting that Pi's word settled with this snapshot, once.
    public mutating func follow(_ snapshot: Live.Snapshot) -> (id: String, setting: LiveSetting)? {
        let instance = snapshot.session.instance
        guard var entry = asked[instance], entry.setting.status == .asking else { return nil }
        entry.setting.follow(snapshot, id: entry.id)
        asked[instance] = entry
        return entry.setting.status == .asking ? nil : (entry.id, entry.setting)
    }

    /// The instance is over: its setting goes; one still asked is uncertain,
    /// once.
    public mutating func over(_ instance: String) -> (id: String, setting: LiveSetting)? {
        guard var entry = asked.removeValue(forKey: instance), entry.setting.status == .asking else { return nil }
        entry.setting.lose(Self.ended)
        return (entry.id, entry.setting)
    }

    /// No word of Pi in time: uncertain, once.
    public mutating func timedOut(_ id: String, instance: String, why: String) -> LiveSetting? {
        guard var entry = asked[instance], entry.id == id, entry.setting.status == .asking else { return nil }
        entry.setting.lose(why)
        asked[instance] = entry
        return entry.setting
    }

    /// Its note was read.
    public mutating func forget(_ instance: String) { asked[instance] = nil }

    static let ended = "the agent ended before Pi's word"
}

// MARK: - The JSON (etd's agents.json and live.json, for the tests)

extension Live.Managed: Decodable {
    private enum Keys: String, CodingKey { case agent, ready, why, sessions }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(agent: try c.decode(String.self, forKey: .agent), ready: try c.decode(Bool.self, forKey: .ready),
                  why: try c.decodeIfPresent(String.self, forKey: .why), sessions: try c.decode([Live.ManagedSession].self, forKey: .sessions))
    }
}

extension Live.ManagedSession: Decodable {
    private enum Keys: String, CodingKey {
        case name, cwd, source, leaf, state, instance, resumable, started, ended
        case sessionId = "session_id"
        case trustProject = "trust_project"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(name: try c.decode(String.self, forKey: .name), sessionId: try c.decode(String.self, forKey: .sessionId),
                  cwd: try c.decode(String.self, forKey: .cwd), source: try c.decodeIfPresent(Live.Source.self, forKey: .source),
                  leaf: try c.decodeIfPresent(String.self, forKey: .leaf), state: try c.decode(String.self, forKey: .state),
                  instance: try c.decodeIfPresent(String.self, forKey: .instance), resumable: try c.decode(Bool.self, forKey: .resumable),
                  trustProject: try c.decode(Bool.self, forKey: .trustProject),
                  started: Date(timeIntervalSince1970: Double(try c.decode(UInt64.self, forKey: .started))),
                  ended: try c.decodeIfPresent(UInt64.self, forKey: .ended).map { Date(timeIntervalSince1970: Double($0)) })
    }
}
