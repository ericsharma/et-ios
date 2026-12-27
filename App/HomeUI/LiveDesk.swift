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

    @ObservationIgnored private let logbook: Logbook
    @ObservationIgnored private let log: @MainActor (String) -> Void
    /// The last feed of each instance: a new follow goes on where it was.
    @ObservationIgnored private var feeds: [String: LiveFollow] = [:]
    /// Pages that follow each instance now.
    @ObservationIgnored private var following: [String: Int] = [:]
    /// Where each instance runs, "machine/session": its questions stay
    /// there for a minute after it ended.
    @ObservationIgnored private var places: [String: String] = [:]

    init(logbook: Logbook, log: @escaping @MainActor (String) -> Void) {
        self.logbook = logbook
        self.log = log
    }

    // MARK: - Lookups

    /// The live session in this manymux session now.
    func session(machine: String, name: String) -> Live.Session? { logbook.live(machine: machine, mmSession: name) }

    /// What is known of it now; with Do not record, without its words. nil:
    /// no live session there, or nothing heard of it yet.
    func snapshot(machine: String, name: String) -> Live.Snapshot? {
        guard let session = session(machine: machine, name: name), var snapshot = snapshots[session.instance] else { return nil }
        if logbook.isPaused(machine: machine, mmSession: name) { snapshot.withhold() }
        return snapshot
    }

    /// Its questions as cards, the open ones first. None while it is not
    /// recorded.
    func asks(machine: String, name: String) -> [LiveAsk] {
        let session = session(machine: machine, name: name)
        guard session?.withheld != true, !logbook.isPaused(machine: machine, mmSession: name) else { return [] }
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
                let feed = try await host.liveFollow(instance, after: feeds[instance])
                feeds[instance] = feed
                pause = 1
                let ended = try await withTaskCancellationHandler {
                    while let update = try await feed.next() {
                        take(update, instance: instance)
                    }
                    return true
                } onCancel: {
                    feed.close()
                }
                if ended {
                    over(instance, why: "The agent has ended.")
                    return
                }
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
            do {
                take(Live.Update(snapshot: try await host.liveSnapshot(instance), fresh: true), instance: instance)
            } catch Live.Failure.gone(_) {
                over(instance, why: "The agent has ended.")
            } catch {
                log("Live \(machine): questions: \(error)")
            }
        }
    }

    private func take(_ update: Live.Update, instance: String) {
        let snapshot = update.snapshot
        places[instance] = snapshot.machine + "/" + snapshot.session.mmSession
        if snapshots[instance] != snapshot { snapshots[instance] = snapshot }
        let cards = snapshot.asks(after: asks[instance] ?? [], closed: update.closed)
        if asks[instance] != cards { asks[instance] = cards }
        if var box = outboxes[instance] {
            box.follow(snapshot)
            if outboxes[instance] != box { outboxes[instance] = box }
        }
    }

    /// The instance is gone: its questions are stale, and its commands that
    /// had no last word are not known.
    private func over(_ instance: String, why: String) {
        snapshots[instance] = nil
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
    func send(_ order: Live.Order, to session: Live.Session, on machine: String) async -> Live.Sent {
        guard let host = logbook.host(machine) else { return .failed(.link("\(Nicknames.shared.machine(machine)) is not connected")) }
        let id = UUID().uuidString
        let instance = session.instance
        outboxes[instance, default: LiveOutbox()].add(id: id, instance: instance, generation: session.generation,
                                                      action: order.action, text: order.text)
        let sent = await Live.deliver(pause: { try? await Task.sleep(for: .seconds($0 == 0 ? 1 : 3)) }) { again in
            try await host.liveCommand(instance: instance, generation: session.generation, id: id, order, again: again)
        }
        outboxes[instance, default: LiveOutbox()].take(sent, for: id)
        log("Live \(machine)/\(session.mmSession): \(order.action.rawValue) → \(sent)")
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
        do {
            now = try await host.liveSnapshot(ask.instance)
        } catch Live.Failure.gone(_) {
            now = nil
        } catch {
            log("Live \(ask.machine): before an answer: \(error)")
            return setAsk(ask.id, .open)
        }
        if let now { take(Live.Update(snapshot: now, fresh: true), instance: ask.instance) }
        if let stale = ask.check(now) { return setAsk(ask.id, stale) }
        guard let session = now?.session else { return }
        let sent = await send(.answer(question: ask.question.id, choice: choice), to: session, on: ask.machine)
        setAsk(ask.id, LiveAsk.state(after: sent, choice: choice))
    }

    private func setAsk(_ id: String, _ state: LiveAsk.State) {
        for (instance, cards) in asks {
            guard let i = cards.firstIndex(where: { $0.id == id }) else { continue }
            asks[instance]?[i].state = state
        }
    }
}

extension Live.Snapshot {
    /// Without words: its state and numbers only, as etd sends a session that
    /// is not recorded.
    mutating func withhold() {
        session.withheld = true
        text = nil
        questions = []
        tools = tools.map { var tool = $0; tool.title = nil; return tool }
    }
}
