import ETCore
import Foundation
import Observation

/// What the agents that report live do now, and this device's commands and
/// answers to them (plans/011): the pages and Home of the iPhone, the iPad
/// and the Mac. Only a page on the screen follows its session; Home asks
/// once for the questions of one that waits. Nothing of it is written to a
/// file, the widget's included: the Logbook keeps what stays.
@MainActor @Observable
final class LiveDesk {
    /// The last state of each session followed or asked, by instance.
    private(set) var snapshots: [String: Live.Snapshot] = [:]
    /// Questions as cards, by instance.
    private(set) var asks: [String: [LiveAsk]] = [:]
    /// This device's commands, by instance.
    private(set) var outboxes: [String: LiveOutbox] = [:]
    /// A model, a level or a fork this device asked for, by instance, until
    /// Pi's word (plans/012, Board #395). The page shows what Pi reports,
    /// never this.
    private(set) var settings = LiveSettings()
    /// Managed starts and resumes under way, by machine.
    private(set) var starting: Set<String> = []
    /// Which states may show words, around Do not record (Board #396).
    private(set) var withholding = LiveWithholding()

    @ObservationIgnored private let logbook: Logbook
    @ObservationIgnored private let log: @MainActor (String) -> Void
    /// The last feed of each instance: a new follow goes on where it was.
    @ObservationIgnored private var feeds: [String: LiveFollow] = [:]
    /// Pages that follow each instance now.
    @ObservationIgnored private var following: [String: Int] = [:]
    /// Where each instance runs, "machine/session": its questions stay
    /// there for a minute after it ended.
    @ObservationIgnored private var places: [String: String] = [:]
    /// `change` calls that wait for Pi's word, by command id.
    @ObservationIgnored private var waiting: [String: CheckedContinuation<LiveSetting, Never>] = [:]

    init(logbook: Logbook, log: @escaping @MainActor (String) -> Void) {
        self.logbook = logbook
        self.log = log
    }

    // MARK: - Lookups

    /// The live session in this manymux session now.
    func session(machine: String, name: String) -> Live.Session? { logbook.live(machine: machine, mmSession: name) }

    /// What is known of it now; with Do not record, without its words, from
    /// the tap on, and after Record again until etd answers anew. nil: no
    /// live session there, or nothing heard of it yet.
    func snapshot(machine: String, name: String) -> Live.Snapshot? {
        guard let session = session(machine: machine, name: name), let snapshot = snapshots[session.instance] else { return nil }
        let (paused, revision) = recording(machine, name)
        return withholding.shown(snapshot, paused: paused, revision: revision)
    }

    /// Do not record there now, and the revision of that switch.
    private func recording(_ machine: String, _ name: String) -> (paused: Bool, revision: Int) {
        (logbook.isPaused(machine: machine, mmSession: name), logbook.recordingRevision(machine: machine, mmSession: name))
    }

    /// The revision of the switch of `instance` now: what a request made now
    /// is of.
    private func revision(_ instance: String, on machine: String) -> Int {
        guard let name = name(of: instance, on: machine) else { return 0 }
        return logbook.recordingRevision(machine: machine, mmSession: name)
    }

    /// The manymux session or managed name of `instance`.
    private func name(of instance: String, on machine: String) -> String? {
        logbook.live[machine]?.first { $0.instance == instance }?.name ?? places[instance].map { String($0.dropFirst(machine.count + 1)) }
    }

    /// Its questions as cards, the open ones first. None while it is not
    /// recorded.
    func asks(machine: String, name: String) -> [LiveAsk] {
        let session = session(machine: machine, name: name)
        let (paused, revision) = recording(machine, name)
        guard session?.withheld != true, !paused,
              session.map({ withholding.shows($0.instance, paused: paused, revision: revision) }) ?? true else { return [] }
        let here = asks.filter { places[$0.key] == machine + "/" + name }.values.joined()
        // Another process under the same name: what the last one asked is
        // over, never open here.
        let all = here.filter { $0.shows() && ($0.instance == session?.instance || !$0.isOpen) }
        return all.sorted { ($0.isOpen ? 0 : 1) < ($1.isOpen ? 0 : 1) }
    }

    /// It waits for an answer here: Home ranks it with the questions.
    func asksOwner(machine: String, name: String) -> Bool { asks(machine: machine, name: name).contains(where: \.isOpen) }

    func outbox(machine: String, name: String) -> LiveOutbox? {
        session(machine: machine, name: name).flatMap { outboxes[$0.instance] }
    }

    /// The setting this device asked for there, while it is on its way or
    /// just answered.
    func setting(machine: String, name: String) -> LiveSetting? {
        session(machine: machine, name: name).flatMap { settings[$0.instance] }
    }

    /// Whether `machine` can start a managed Pi, and those it ran. nil: its
    /// etd is too old, or has not answered yet.
    func managed(on machine: String) -> Live.Managed? { logbook.managed[machine] }

    /// The conversation of the managed session `name` there that this page
    /// shows: the running one, else the newest that ended.
    func managedSession(machine: String, name: String) -> Live.ManagedSession? {
        logbook.managed[machine]?.session(named: name)
    }

    // MARK: - Following

    /// Follows the session while the caller's task runs: a page on the
    /// screen. Gaps, another conversation and a broken connection come back
    /// as a new snapshot; the app in the background or a hidden page cancels
    /// it, and the next follow goes on from the last one.
    func follow(machine: String, instance: String) async {
        following[instance, default: 0] += 1
        defer {
            following[instance, default: 1] -= 1
            if following[instance] == 0 { following[instance] = nil }
        }
        var pause = 1.0
        while !Task.isCancelled {
            guard let host = logbook.host(machine) else {
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            do {
                let asked = revision(instance, on: machine)
                let feed = try await host.liveFollow(instance, after: feeds[instance])
                feeds[instance] = feed
                pause = 1
                let ended = try await withTaskCancellationHandler {
                    while let update = try await feed.next() {
                        take(update, instance: instance, asked: asked)
                        // Recorded again since this feed began: what it
                        // has may be of the paused time. A new one from etd.
                        if asksAnew(instance, on: machine) { return false }
                    }
                    return true
                } onCancel: {
                    feed.close()
                }
                if ended {
                    over(instance, why: "The agent has ended.")
                    return
                }
                feed.close()
                feeds[instance] = nil
            } catch Live.Failure.gone(_) {
                over(instance, why: "The agent has ended.")
                return
            } catch Live.Failure.unsupported(let message) {
                log("Live \(machine): \(message)")
                return
            } catch {
                if Task.isCancelled { return }
                log("Live \(machine) \(instance.prefix(8)): \(error)")
                try? await Task.sleep(for: .seconds(pause))
                pause = min(pause * 2, 15)
            }
        }
    }

    /// The questions of sessions that wait and that no page follows, for
    /// Home; and a closed one of before as stale. Asked with the news.
    func refreshWaiting() async {
        var due: [(machine: String, instance: String)] = []
        for (machine, sessions) in logbook.live {
            for session in sessions where following[session.instance] == nil && !session.withheld {
                let open = asks[session.instance]?.contains(where: \.isOpen) == true
                if session.state == "waiting" || open { due.append((machine, session.instance)) }
            }
        }
        // Ended: what it asked is over.
        let running = Set(logbook.live.values.joined().map(\.instance))
        for instance in asks.keys where !running.contains(instance) && following[instance] == nil {
            over(instance, why: "The agent has ended.")
        }
        for (machine, instance) in due {
            guard let host = logbook.host(machine) else { continue }
            let asked = revision(instance, on: machine)
            do {
                take(Live.Update(snapshot: try await host.liveSnapshot(instance), fresh: true), instance: instance, asked: asked)
            } catch Live.Failure.gone(_) {
                over(instance, why: "The agent has ended.")
            } catch {
                log("Live \(machine): questions: \(error)")
            }
        }
    }

    /// `asked`: the switch revision (Do not record) when it was asked for.
    private func take(_ update: Live.Update, instance: String, asked: Int) {
        let snapshot = update.snapshot
        places[instance] = snapshot.machine + "/" + snapshot.session.name
        var shown = withholding
        shown.took(instance, asked: asked)
        if shown != withholding { withholding = shown }
        if snapshots[instance] != snapshot { snapshots[instance] = snapshot }
        let cards = snapshot.asks(after: asks[instance] ?? [], closed: update.closed)
        if asks[instance] != cards { asks[instance] = cards }
        if var box = outboxes[instance] {
            box.follow(snapshot)
            if outboxes[instance] != box { outboxes[instance] = box }
        }
        if let settled = settings.follow(snapshot) { wake(settled.id, settled.setting) }
    }

    private func asksAnew(_ instance: String, on machine: String) -> Bool {
        guard let name = name(of: instance, on: machine) else { return false }
        let (paused, revision) = recording(machine, name)
        return withholding.asksAnew(instance, paused: paused, revision: revision)
    }

    /// The instance is gone: its questions are stale, and its commands that
    /// had no last word are not known.
    private func over(_ instance: String, why: String) {
        snapshots[instance] = nil
        withholding.forget(instance)
        if let lost = settings.over(instance) { wake(lost.id, lost.setting) }
        feeds[instance]?.close()
        feeds[instance] = nil
        if let cards = asks[instance] {
            let stale = cards.map { card -> LiveAsk in
                var card = card
                if !card.isOpen, case .answered = card.state { return card }
                if case .stale = card.state { return card }
                card.state = .stale(why)
                return card
            }
            asks[instance] = stale.contains { $0.shows() } ? stale : nil
        }
        if asks[instance] == nil { places[instance] = nil }
    }

    // MARK: - Commands

    /// Sends `order` to the session once at most. A send with no answer is
    /// asked again with the same id; after that it is uncertain, and nothing
    /// of it is ever typed into the terminal.
    /// `listed`: the page lists it with this device's commands (a setting
    /// has a note of its own instead).
    func send(_ order: Live.Order, to session: Live.Session, on machine: String, id: String = UUID().uuidString,
              listed: Bool = true) async -> Live.Sent {
        guard let host = logbook.host(machine) else { return .failed(.link("\(Nicknames.shared.machine(machine)) is not connected")) }
        let instance = session.instance
        if listed {
            outboxes[instance, default: LiveOutbox()].add(id: id, instance: instance, generation: session.generation,
                                                          action: order.action, text: order.text)
        }
        let sent = await Live.deliver(pause: { try? await Task.sleep(for: .seconds($0 == 0 ? 1 : 3)) }) { again in
            try await host.liveCommand(instance: instance, generation: session.generation, id: id, order, again: again)
        }
        if listed { outboxes[instance, default: LiveOutbox()].take(sent, for: id) }
        log("Live \(machine)/\(session.name): \(order.action.rawValue) → \(sent)")
        return sent
    }

    // MARK: - Managed sessions (plans/012)

    /// A model, a level or a fork, while it is idle. What the page shows
    /// changes only with Pi's word in the feed; this keeps what was asked
    /// until then, and why nothing changed. Returns with Pi's word: done,
    /// refused, or uncertain when the session ended or no word came in
    /// `settingWait` (Board #395). One at a time in a session.
    func change(_ kind: LiveSetting.Kind, of session: Live.Session, on machine: String) async -> LiveSetting {
        let order: Live.Order = switch kind {
        case .model(let id): .setModel(id)
        case .thinking(let level): .setThinking(level)
        case .fork(let entry): .fork(entry: entry)
        }
        let id = UUID().uuidString, instance = session.instance
        guard settings.ask(kind, in: session, id: id) != nil else {
            return LiveSetting(kind: kind, status: .refused("Pi has not answered the last change yet. Nothing was sent: try again once it has."))
        }
        let sent = await send(order, to: session, on: machine, id: id, listed: false)
        let setting = settings.answered(sent, id: id, kind: kind, instance: instance, now: snapshots[instance])
        guard setting.status == .asking else { return setting }
        // Pi's word comes in the feed (`take`), or the session ends (`over`).
        let giveUp = Task { [weak self] in
            try? await Task.sleep(for: Self.settingWait)
            guard !Task.isCancelled, let self,
                  let lost = self.settings.timedOut(id, instance: instance, why: "no word from Pi in 30 s") else { return }
            self.wake(id, lost)
        }
        defer { giveUp.cancel() }
        return await withCheckedContinuation { waiting[id] = $0 }
    }

    private static let settingWait: Duration = .seconds(30)

    private func wake(_ id: String, _ setting: LiveSetting) {
        waiting.removeValue(forKey: id)?.resume(returning: setting)
    }

    /// The note of a setting goes once it has been read.
    func forgetSetting(of session: Live.Session) {
        settings.forget(session.instance)
    }

    /// Starts a managed Pi in `folder`, or resumes the ended conversation
    /// `resume`: only from the owner's tap, with a new id for it. A start
    /// with no answer is asked again with the same id, never with another.
    func start(on machine: String, folder: String?, resume: String? = nil, model: String? = nil,
               trustProject: Bool = false) async -> Live.Started {
        guard let host = logbook.host(machine) else { return .refused("\(Nicknames.shared.machine(machine)) is not connected") }
        let start = Live.Start(cwd: resume == nil ? folder : nil, model: model, trustProject: trustProject, resume: resume)
        starting.insert(machine)
        defer { starting.remove(machine) }
        log("Managed \(machine): \(resume == nil ? "start in \(folder ?? "?")" : "resume \(resume ?? "")") (\(start.id.prefix(8)))")
        let started = await Live.start(machine: Nicknames.shared.machine(machine),
                                       pause: { try? await Task.sleep(for: .seconds($0 == 0 ? 2 : 5)) }) {
            try await host.liveStart(start)
        }
        log("Managed \(machine): \(started)")
        await logbook.reloadLive(machine)
        return started
    }

    /// Asks `machine` for its live and managed sessions now.
    func reload(_ machine: String) async { await logbook.reloadLive(machine) }

    /// Ends a managed session, and what it does now.
    func close(_ session: Live.Session, on machine: String) async -> Live.Sent {
        let sent = await send(.close, to: session, on: machine, listed: false)
        await logbook.reloadLive(machine)
        return sent
    }

    /// Answers a question: checks first that it is still open, then sends
    /// the choice. The first answer of any device wins; a closed question is
    /// stale here too.
    func answer(_ ask: LiveAsk, choice: Int) async {
        guard ask.isOpen, ask.question.choices.indices.contains(choice) else { return }
        setAsk(ask.id, .answering(choice))
        guard let host = logbook.host(ask.machine) else {
            return setAsk(ask.id, .open)
        }
        let now: Live.Snapshot?
        let asked = revision(ask.instance, on: ask.machine)
        do {
            now = try await host.liveSnapshot(ask.instance)
        } catch Live.Failure.gone(_) {
            now = nil
        } catch {
            log("Live \(ask.machine): before an answer: \(error)")
            return setAsk(ask.id, .open)
        }
        if let now { take(Live.Update(snapshot: now, fresh: true), instance: ask.instance, asked: asked) }
        if let stale = ask.check(now) { return setAsk(ask.id, stale) }
        guard let session = now?.session else { return }
        let sent = await send(.answer(question: ask.question.id, choice: choice), to: session, on: ask.machine)
        setAsk(ask.id, LiveAsk.state(after: sent, choice: choice))
    }

    /// Answers a question that asks for a text (a managed session's), or
    /// closes it with no answer (`text` nil): checked first, as a choice.
    /// Its card shows it as choice -1.
    func answer(_ ask: LiveAsk, text: String?) async {
        guard ask.isOpen else { return }
        setAsk(ask.id, .answering(-1))
        guard let host = logbook.host(ask.machine) else { return setAsk(ask.id, .open) }
        let now: Live.Snapshot?
        let asked = revision(ask.instance, on: ask.machine)
        do {
            now = try await host.liveSnapshot(ask.instance)
        } catch Live.Failure.gone(_) {
            now = nil
        } catch {
            log("Live \(ask.machine): before an answer: \(error)")
            return setAsk(ask.id, .open)
        }
        if let now { take(Live.Update(snapshot: now, fresh: true), instance: ask.instance, asked: asked) }
        if let stale = ask.check(now) { return setAsk(ask.id, stale) }
        guard let session = now?.session else { return }
        if let text {
            let sent = await send(.answerText(question: ask.question.id, text: text), to: session, on: ask.machine)
            setAsk(ask.id, LiveAsk.state(after: sent, choice: -1))
        } else {
            let sent = await send(.dismiss(question: ask.question.id), to: session, on: ask.machine, listed: false)
            let state = LiveAsk.state(after: sent, choice: -1)
            setAsk(ask.id, state == .answered(-1) ? .stale("You closed it without an answer.") : state)
        }
    }

    private func setAsk(_ id: String, _ state: LiveAsk.State) {
        for (instance, cards) in asks {
            guard let i = cards.firstIndex(where: { $0.id == id }) else { continue }
            asks[instance]?[i].state = state
        }
    }
}
