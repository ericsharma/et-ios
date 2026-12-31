import struct EtLink.AgentProfile
import ETCore
import Foundation
import Observation

/// Every session of every machine, ranked by who needs the owner
/// (docs/PLAN-focus.md §3.1): the manymux lists, joined with the Logbook
/// (state, last words, project; every machine is in it) and the Board (its
/// task, and a permission prompt that waits). The iPhone's Home, the iPad's
/// and the Mac's sidebar show it, and it asks only while one does. The
/// iPhone's widget gets the top of it.
@MainActor @Observable
final class AgentFeed {
    struct Row: Identifiable, Equatable {
        let machine: String
        let name: String
        var group: AgentGroup
        /// Without this device's nickname (`displayTitle` has it).
        var title: String
        /// The agent's last words, one line.
        var said: String?
        /// The question it waits with; nil at a permission prompt.
        var ask: Ask?
        /// Its live transcript, for the Read view; nil if it is not recorded.
        var transcript: LogbookKey?
        var project: String?
        var active: Date
        var attached: Int
        var profile: AgentProfile?
        /// Its agent's side asks the owner (a live question, plans/011): the
        /// card has it, from memory only.
        var asksLive = false
        /// What it wants at its permission prompt or menu, as the Board says
        /// it: a command, or a question with its choices.
        var wantsAtPrompt: String?
        /// An error ended its turn: why ("" when not known).
        var failure: String?
        /// A managed session that ended (plans/012): how. Its page shows the
        /// transcript, and Resume only on a tap.
        var ended: String?

        var id: String { machine + "/" + name }
        var isAgent: Bool { profile != nil || said != nil }
        /// It waits at a permission prompt or a menu, which only the terminal
        /// has.
        var atPrompt: Bool { group == .asks && ask == nil && !asksLive && !managed && failure == nil }
        /// etd runs it with no terminal (plans/012): nothing of a terminal
        /// is offered for it.
        var managed: Bool { Live.isManaged(name) }
    }

    /// What an agent's last reply asks. `id`: that message.
    struct Ask: Equatable {
        let id: String
        let text: String
        /// "Yes" answers it.
        let yes: Bool
    }

    /// In order; the quiet ones last.
    private(set) var rows: [Row] = []
    /// Board changes to confirm, and work to review: they wait too.
    private(set) var confirms: [BoardConfirm] = []
    private(set) var review: [BoardTask] = []
    /// Agents' questions with choices to tap (Board #447): cards too.
    private(set) var questions: [BoardTask] = []
    /// Files each session's folder changed, by "machine/session" (Board #448).
    private var changes: [String: Int] = [:]
    @ObservationIgnored private var changesAsked: [String: Date] = [:]
    /// Open Board tasks for the owner that are not in `review` or `questions`.
    private(set) var tasksForYou = 0
    /// Those, and the changes to confirm: the count on the ⋯ button, and on
    /// the Mac's Board row.
    private(set) var forYou = 0
    /// The Logbook and the Board answered once (or failed).
    private(set) var loaded = false
    /// A finger moves the list, or the pointer is on it: the order waits.
    @ObservationIgnored var hold = false

    @ObservationIgnored private let logbook: Logbook
    @ObservationIgnored private let archive: @MainActor () -> IrohHost?
    @ObservationIgnored private let log: @MainActor (String) -> Void
    @ObservationIgnored private var boardAgents: [String: BoardAgent] = [:]
    @ObservationIgnored private var rank = AgentRank()
    @ObservationIgnored private var refreshing = false
    /// When the Logbook and the Board both answered last.
    @ObservationIgnored private(set) var news: Date?
    /// The agents that report live, and this device's commands to them.
    @ObservationIgnored let live: LiveDesk
    /// "Since you left" (Board #351): the news by project, from the same
    /// overview and rows.
    @ObservationIgnored let catchUp: CatchUpFeed
    /// Questions answered from this device: gone at once, not only when the
    /// Logbook has the answer.
    private static var answered: Set<String> = []
    /// Questions the owner put aside ("Not now"), by session id.
    @ObservationIgnored private var aside: [String: String]
    /// The last output of sessions with no transcript, by id.
    @ObservationIgnored private var output: [String: Date] = [:]
    /// When the owner last had each session on the screen, on any device.
    @ObservationIgnored private var opened: OpenedTimes
    @ObservationIgnored private var sharing = false
    private static let openedKey = "agents.opened"
    private static let asideKey = "agents.aside"

    /// `after`: the agents at work keep the order they have there. `logbook`:
    /// the app's own, if it has one.
    init(after last: AgentFeed? = nil, logbook: Logbook? = nil, archive: @escaping @MainActor () -> IrohHost?,
         log: @escaping @MainActor (String) -> Void) {
        self.archive = archive
        self.log = log
        self.logbook = logbook ?? Logbook(archive: archive, hosts: { [:] }, log: log)
        live = LiveDesk(logbook: self.logbook, log: log)
        catchUp = CatchUpFeed { op in
            guard let host = archive() else { throw CatchUpFeed.Offline() }
            return try await host.board(op)
        }
        let saved = UserDefaults.standard.dictionary(forKey: Self.openedKey) as? [String: Double] ?? [:]
        opened = OpenedTimes(saved.mapValues(Date.init(timeIntervalSince1970:)))
        aside = UserDefaults.standard.dictionary(forKey: Self.asideKey) as? [String: String] ?? [:]
        if let last { (rank, output) = (last.rank, last.output) }
    }

    // MARK: - Lookups

    func transcriptBytes(_ key: LogbookKey) -> UInt64 { logbook.bytes(key) }

    /// The Logbook has this transcript: a managed Pi's page loads it only
    /// then (plans/012).
    func hasTranscript(_ key: LogbookKey) -> Bool { logbook.session(key) != nil }

    /// The owner said Do not record for this session.
    func isPaused(machine: String, name: String) -> Bool { logbook.isPaused(machine: machine, mmSession: name) }

    // MARK: - Changes (Board #448)

    /// The folder to ask etd about for a session's Changes: its newest
    /// transcript's. Nil: none, or the session is on Do not record.
    func changesFolder(machine: String, name: String) -> String? {
        let folder = logbook.newest(machine: machine, mmSession: name)?.cwd
        return SessionChanges.asks(folder: folder, paused: isPaused(machine: machine, name: name)) ? folder : nil
    }

    /// The count on a session's Changes button, as etd last said. Nil:
    /// nothing to show, or not known: no button.
    func changesCount(machine: String, name: String) -> Int? { changes[machine + "/" + name] }

    /// Asks the session's machine, at most once a minute unless `force`.
    /// One that does not answer (asleep, an older etd) has no button.
    func refreshChanges(machine: String, name: String, host: IrohHost?, force: Bool = false) async {
        let id = machine + "/" + name
        if !force, let asked = changesAsked[id], Date.now.timeIntervalSince(asked) < 60 { return }
        changesAsked[id] = .now
        guard let host, let folder = changesFolder(machine: machine, name: name) else { return took(nil, machine: machine, name: name) }
        took(try? await host.folderChanges(session: name, folder: folder, sinceStart: false), machine: machine, name: name)
    }

    /// What etd said of a session's folder, from here or from its page.
    func took(_ found: FolderChanges?, machine: String, name: String) {
        let count = found.flatMap { SessionChanges.count(why: $0.why, uncommitted: $0.uncommitted, sinceBegan: $0.sinceBegan) }
        if changes[machine + "/" + name] != count { changes[machine + "/" + name] = count }
    }

    /// The git branch of the checkout a transcript works in, when known.
    func gitBranch(_ key: LogbookKey) -> String? { logbook.session(key)?.branch }

    func transcriptAgent(_ key: LogbookKey) -> String? { logbook.agent(key) }

    /// The branch of a transcript to read: where Pi is now; nil: the last
    /// line's.
    func branch(_ key: LogbookKey) -> String? { logbook.branch(key) }

    func row(machine: String, name: String) -> Row? {
        rows.first { $0.machine == machine && $0.name == name }
    }

    func rows(in group: AgentGroup) -> [Row] { rows.filter { $0.group == group } }

    /// The list as it is shown, for ⌘1–9: ranked, without the quiet ones; or
    /// machine by machine.
    func listed(by machines: [MmMachine]?) -> [Row] {
        guard let machines else { return rows.filter { $0.group != .quiet } }
        return machines.flatMap { machine in rows.filter { $0.machine == machine.name } }
    }

    /// The Board can give it a message: its machine has the hooks.
    func isOnBoard(machine: String, name: String) -> Bool { boardAgents[machine + "/" + name] != nil }

    /// The agents a file can go to, in this order.
    var picks: [SessionPick] {
        // A managed session has no prompt to type a path at (plans/012).
        rows.filter { $0.isAgent && $0.group != .quiet && !$0.managed }.map {
            SessionPick(machine: $0.machine, name: $0.name, title: $0.displayTitle, place: $0.place)
        }
    }

    /// Where agents ran, and when.
    var folders: [FolderUse] {
        logbook.sessions.map { FolderUse(machine: $0.key.machine, folder: $0.cwd, last: $0.last) }
    }

    /// Everything that waits for an answer.
    var waiting: Int { rows(in: .asks).count + confirms.count + review.count + questions.count }

    /// Home's heading.
    var headline: String {
        HomeSnapshot.headline(waiting: waiting, done: rows(in: .done).count, working: rows(in: .working).count)
    }

    // MARK: - Refresh

    /// The Logbook's and the Board's news; then call `update`. False: not
    /// both have answered.
    @discardableResult
    func refresh() async -> Bool {
        guard !refreshing, let host = archive() else { return false }
        refreshing = true
        defer { refreshing = false }
        async let answer = try? host.board(.overview)
        let logged = await logbook.reloadNews()
        await live.refreshWaiting()
        let overview = await answer
        if let overview {
            take(overview)
            // What could not be sent when it was opened.
            Task { await shareOpened() }
        }
        let complete = logged && overview != nil
        if complete { news = .now }
        if !loaded { log("Home: \(logbook.sessions.filter(\.isLive).count) live transcripts, \(boardAgents.count) Board agents") }
        loaded = true
        return complete
    }

    /// The Board's news; its screen reads them too.
    func take(_ overview: BoardReply) {
        opened.take(overview.opened)
        catchUp.take(read: overview.read)
        boardAgents = Dictionary((overview.agents ?? []).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let review = overview.review ?? []
        if review != self.review { self.review = review }
        if (overview.confirms ?? []) != confirms { confirms = overview.confirms ?? [] }
        let tasks = overview.forYou ?? []
        let questions = tasks.filter { BoardQuestion.asks(forWho: $0.forWho, state: $0.status.state, choices: $0.choices) }
        if questions != self.questions { self.questions = questions }
        let carded = Set(review.map(\.id) + questions.map(\.id))
        let count = tasks.filter { !carded.contains($0.id) }.count
        if count != tasksForYou { tasksForYou = count }
        if tasks.count + confirms.count != forYou { forYou = tasks.count + confirms.count }
    }

    /// Ranks the sessions the machines list now.
    func update(_ machines: [MmMachine], now: Date = .now) {
        guard !hold else { return }
        // The newest transcript under a session's name decides, also if it
        // has ended: an older one can still say "idle".
        var newest: [String: LogbookSession] = [:]
        for session in logbook.sessions where !session.mmSession.isEmpty {
            let id = session.key.machine + "/" + session.mmSession
            if let known = newest[id], (known.last, known.isLive ? 1 : 0) >= (session.last, session.isLive ? 1 : 0) { continue }
            newest[id] = session
        }
        var facts: [AgentFacts] = []
        var made: [String: Row] = [:]
        var output: [String: Date] = [:]
        for machine in machines {
            for info in machine.sessions {
                let id = machine.name + "/" + info.name
                guard made[id] == nil else { continue }
                let started = info.started > 0 ? Date(timeIntervalSince1970: Double(info.started)) : nil
                let session = newest[id].flatMap {
                    $0.isLive && SessionTranscript.belongs(last: $0.last, started: started, command: info.command) ? $0 : nil
                }
                let agent = boardAgents[id]
                let profile = AgentProfile.matching(command: info.command, name: info.name, title: info.title,
                                                    verified: logbook.agent(machine: machine.name, mmSession: info.name))
                let active: Date
                if let session {
                    active = session.last
                } else {
                    // Whole seconds, so the same moment counts a little
                    // differently each time: keep the first.
                    let heard = now.addingTimeInterval(-Double(info.idleSecs))
                    let known = self.output[id]
                    active = known.map { abs($0.timeIntervalSince(heard)) < 3 ? $0 : heard } ?? heard
                    output[id] = active
                }
                let entry = session.flatMap { logbook.entry($0) }
                let ask = entry.flatMap { entry -> Ask? in
                    guard let text = entry.ask, let askID = entry.askID, !Self.answered.contains(askID), aside[id] != askID else { return nil }
                    return Ask(id: askID, text: text, yes: entry.askYes)
                }
                let reported = agent.map { Date(timeIntervalSince1970: Double($0.seen)) }
                let asked = agent?.state == "needs-you" ? reported : nil
                let failed = agent?.state == "failed" ? reported : nil
                let liveSession = live.session(machine: machine.name, name: info.name)
                let asksLive = live.asksOwner(machine: machine.name, name: info.name)
                facts.append(AgentFacts(id: id, isAgent: profile != nil || session != nil || liveSession != nil,
                                        working: session?.status == "busy" || liveSession?.state == "busy",
                                        asked: asked, failed: failed, question: ask != nil || asksLive, active: active,
                                        opened: opened[id], bell: info.bells > 0))
                made[id] = Row(
                    machine: machine.name, name: info.name, group: .quiet,
                    title: AgentRank.title(task: agent?.doing.first?.title, terminal: info.title, headline: entry?.headline,
                                           name: info.name, program: profile?.name),
                    said: entry?.said,
                    ask: ask,
                    transcript: session.flatMap { $0.paused ? nil : $0.key },
                    project: agent?.project.flatMap { $0.isEmpty ? nil : $0 }
                        ?? session.flatMap { AgentRank.project(repo: $0.repo, cwd: $0.cwd) },
                    active: active, attached: info.attached, profile: profile, asksLive: asksLive,
                    wantsAtPrompt: asked == nil ? nil : agent?.about, failure: failed == nil ? nil : agent?.about ?? "")
            }
        }
        for (id, row, fact) in managedRows(newest: newest, now: now) where made[id] == nil {
            facts.append(fact)
            made[id] = row
        }
        self.output = output
        let ranked = rank.order(facts, now: now).compactMap { id, group -> Row? in
            guard var row = made[id] else { return nil }
            row.group = group
            return row
        }
        if ranked != rows { rows = ranked }
        catchUp.take(rows: ranked, live: live)
    }

    /// The managed sessions (plans/012), which no machine's manymux lists:
    /// those that run, and for a while those that ended, so a restart of etd
    /// or a crash is seen and nothing starts again by itself.
    private func managedRows(newest: [String: LogbookSession], now: Date) -> [(String, Row, AgentFacts)] {
        var rows: [(String, Row, AgentFacts)] = []
        var names: Set<String> = []
        let profile = AgentProfile.matching(command: "pi", name: "pi", title: "", verified: "pi")
        func add(machine: String, name: String, cwd: String, live: Live.Session?, ended: Live.ManagedSession?, started: Date) {
            let id = machine + "/" + name
            guard names.insert(id).inserted else { return }
            let session = newest[id]
            let entry = session.flatMap { logbook.entry($0) }
            let paused = logbook.isPaused(machine: machine, mmSession: name)
            // Running: its conversation now, also before the Logbook has it.
            let key = live.map { LogbookKey(machine: machine, sessionId: $0.sessionId) } ?? session?.key
            let asksLive = self.live.asksOwner(machine: machine, name: name)
            // A question its last reply ends with: only while it runs, as a
            // prompt through etd.
            let ask = live == nil ? nil : entry.flatMap { entry -> Ask? in
                guard let text = entry.ask, let askID = entry.askID, !Self.answered.contains(askID), aside[id] != askID else { return nil }
                return Ask(id: askID, text: text, yes: entry.askYes)
            }
            let active = session?.last ?? ended?.ended ?? started
            let folder = (cwd as NSString).lastPathComponent
            rows.append((id,
                         Row(machine: machine, name: name, group: .quiet,
                             title: AgentRank.title(task: nil, terminal: "", headline: entry?.headline, name: "Pi in \(folder)", program: "Pi"),
                             // Not recorded: the page shows no words, but takes
                             // a message, as there is no terminal.
                             said: paused ? nil : entry?.said, ask: paused ? nil : ask, transcript: key,
                             project: session.flatMap { AgentRank.project(repo: $0.repo, cwd: $0.cwd) } ?? (folder.isEmpty ? nil : folder),
                             active: active, attached: 0, profile: profile, asksLive: asksLive, ended: live == nil ? ended?.endedNote : nil),
                         AgentFacts(id: id, isAgent: true, working: live?.state == "busy", asked: nil, question: ask != nil || asksLive,
                                    active: active,
                                    opened: opened[id], bell: false)))
        }
        for (machine, live) in logbook.runningManaged() {
            let known = self.live.managedSession(machine: machine, name: live.name)
            add(machine: machine, name: live.name, cwd: known?.cwd ?? newest[machine + "/" + live.name]?.cwd ?? "", live: live, ended: nil,
                started: known?.started ?? now)
        }
        for (machine, list) in logbook.managed {
            for ended in list.sessions where !ended.running {
                // Closed by the owner: an hour; else two days.
                let keep: TimeInterval = ended.state == "closed" ? 3600 : 2 * 86400
                guard now.timeIntervalSince(ended.ended ?? ended.started) < keep else { continue }
                add(machine: machine, name: ended.name, cwd: ended.cwd, live: nil, ended: ended, started: ended.started)
            }
        }
        return rows
    }

    // MARK: - Opened

    /// The session was on the screen until now: what it said so far is read.
    /// Not when it opens: its row stays in its place under the finger.
    func markOpened(machine: String, name: String) {
        let id = machine + "/" + name
        opened.mark(id)
        UserDefaults.standard.set(opened.times.mapValues(\.timeIntervalSince1970), forKey: Self.openedKey)
        Task { await shareOpened() }
    }

    /// Tells the Board, for the owner's other devices. What does not arrive
    /// goes with the next news.
    private func shareOpened() async {
        guard !sharing, let host = archive() else { return }
        sharing = true
        defer { sharing = false }
        while case let due = opened.due(), !due.isEmpty {
            do {
                _ = try await host.board(.opened(due))
            } catch is BoardError {
                // It said no, and would again.
            } catch {
                return
            }
            opened.sent(due)
        }
    }

    // MARK: - Questions

    /// The owner answered it, or it is not open any more.
    func settled(_ askID: String) { Self.answered.insert(askID) }

    /// "Not now": the question leaves the top; the agent's next one is back.
    func putAside(_ row: Row) {
        guard let ask = row.ask else { return }
        aside[row.id] = ask.id
        opened.mark(row.id)
        // Only questions that sessions still have.
        let known = Set(rows.map(\.id))
        aside = aside.filter { known.contains($0.key) }
        UserDefaults.standard.set(aside, forKey: Self.asideKey)
    }

    // MARK: - Board answers

    /// Confirm, Deny or Accept from a card; an error text, or nil.
    func answer(_ op: BoardOp) async -> String? {
        guard let host = archive() else { return "Not connected to the Board's machine yet" }
        do {
            _ = try await host.board(op)
            await refresh()
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }
}

extension AgentFeed.Row {
    /// This device's nickname, else the title.
    @MainActor var displayTitle: String {
        Nicknames.shared.nickname(for: .session(machine: machine, name: name)) ?? title
    }

    /// "etd on trigkey"; with no project the session's name ("bash-2 on
    /// trigkey"), unless the title is that already.
    @MainActor var place: String {
        let machine = Nicknames.shared.machine(machine)
        guard let what = project ?? (name == displayTitle ? nil : name) else { return machine }
        return "\(what) on \(machine)"
    }

    /// "2m", "3h": since its last words.
    func age(now: Date = .now) -> String {
        Manymux.idleLabel(seconds: max(0, Int(now.timeIntervalSince(active))))
    }
}
