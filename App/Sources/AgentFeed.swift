import struct EtLink.AgentProfile
import ETCore
import Foundation
import Observation

/// Every session of every machine, ranked by who needs the owner
/// (docs/PLAN-focus.md §3.1): the manymux lists, joined with the Logbook
/// (state, last words, project; every machine is in it) and the Board (its
/// task, and a permission prompt that waits). It asks only while a list is
/// on the screen (`watch`). The widget gets the top of it.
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

        var id: String { machine + "/" + name }
        var isAgent: Bool { profile != nil || said != nil }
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
    /// Open Board tasks for the owner that are not in `review`.
    private(set) var tasksForYou = 0
    /// Those, and the changes to confirm: the count on the ⋯ button.
    private(set) var forYou = 0
    /// The Logbook and the Board answered once (or failed).
    private(set) var loaded = false
    /// A finger moves the list: the order waits.
    @ObservationIgnored var hold = false

    @ObservationIgnored private let logbook: Logbook
    @ObservationIgnored private let archive: @MainActor () -> IrohHost?
    @ObservationIgnored private let log: @MainActor (String) -> Void
    @ObservationIgnored private var boardAgents: [String: BoardAgent] = [:]
    @ObservationIgnored private var rank = AgentRank()
    @ObservationIgnored private var refreshing = false
    /// When the Logbook and the Board both answered last.
    @ObservationIgnored private var news: Date?
    /// Questions answered from this device: gone at once, not only when the
    /// Logbook has the answer.
    private static var answered: Set<String> = []
    /// Questions the owner put aside ("Not now"), by session id.
    @ObservationIgnored private var aside: [String: String]
    /// The last output of sessions with no transcript, by id.
    @ObservationIgnored private var output: [String: Date] = [:]
    /// When this device last had each session on the screen.
    @ObservationIgnored private var opened: [String: Date]
    private static let openedKey = "agents.opened"
    private static let asideKey = "agents.aside"

    /// `after`: the agents at work keep the order they have there.
    init(after last: AgentFeed? = nil, archive: @escaping @MainActor () -> IrohHost?, log: @escaping @MainActor (String) -> Void) {
        self.archive = archive
        self.log = log
        logbook = Logbook(archive: archive, hosts: { [:] }, log: log)
        let saved = UserDefaults.standard.dictionary(forKey: Self.openedKey) as? [String: Double] ?? [:]
        opened = saved.mapValues(Date.init(timeIntervalSince1970:))
        aside = UserDefaults.standard.dictionary(forKey: Self.asideKey) as? [String: String] ?? [:]
        if let last { (rank, output) = (last.rank, last.output) }
    }

    // MARK: - Lookups

    func transcriptBytes(_ key: LogbookKey) -> UInt64 { logbook.bytes(key) }

    func row(machine: String, name: String) -> Row? {
        rows.first { $0.machine == machine && $0.name == name }
    }

    func rows(in group: AgentGroup) -> [Row] { rows.filter { $0.group == group } }

    /// The Board can give it a message: its machine has the hooks.
    func isOnBoard(machine: String, name: String) -> Bool { boardAgents[machine + "/" + name] != nil }

    /// The agents a file can go to, in this order.
    var picks: [SessionPick] {
        rows.filter { $0.isAgent && $0.group != .quiet }.map {
            SessionPick(machine: $0.machine, name: $0.name, title: $0.displayTitle, place: $0.place)
        }
    }

    /// Where agents ran, and when.
    var folders: [FolderUse] {
        logbook.sessions.map { FolderUse(machine: $0.key.machine, folder: $0.cwd, last: $0.last) }
    }

    /// Everything that waits for an answer.
    var waiting: Int { rows(in: .asks).count + confirms.count + review.count }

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
        await logbook.reload()
        let logged = await logbook.reloadOverview() && logbook.error == nil
        let overview = await answer
        if let overview { take(overview) }
        let complete = logged && overview != nil
        if complete { news = .now }
        if !loaded { log("Home: \(logbook.sessions.filter(\.isLive).count) live transcripts, \(boardAgents.count) Board agents") }
        loaded = true
        return complete
    }

    /// The Board's news; its screen reads them too.
    func take(_ overview: BoardReply) {
        boardAgents = Dictionary((overview.agents ?? []).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let review = overview.review ?? []
        if review != self.review { self.review = review }
        if (overview.confirms ?? []) != confirms { confirms = overview.confirms ?? [] }
        let reviewed = Set(review.map(\.id))
        let tasks = overview.forYou ?? []
        let count = tasks.filter { !reviewed.contains($0.id) }.count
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
                let profile = AgentProfile.matching(command: info.command, name: info.name, title: info.title)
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
                let asked = agent?.state == "needs-you" ? agent.map { Date(timeIntervalSince1970: Double($0.seen)) } : nil
                facts.append(AgentFacts(id: id, isAgent: profile != nil || session != nil, working: session?.status == "busy",
                                        asked: asked, question: ask != nil, active: active, opened: opened[id], bell: info.bells > 0))
                made[id] = Row(
                    machine: machine.name, name: info.name, group: .quiet,
                    title: AgentRank.title(task: agent?.doing.first?.title, terminal: info.title, headline: entry?.headline,
                                           name: info.name, program: profile?.name),
                    said: entry?.said,
                    ask: ask,
                    transcript: session.flatMap { $0.paused ? nil : $0.key },
                    project: agent?.project.flatMap { $0.isEmpty ? nil : $0 }
                        ?? session.flatMap { AgentRank.project(repo: $0.repo, cwd: $0.cwd) },
                    active: active, attached: info.attached, profile: profile)
            }
        }
        self.output = output
        let ranked = rank.order(facts, now: now).compactMap { id, group -> Row? in
            guard var row = made[id] else { return nil }
            row.group = group
            return row
        }
        if ranked != rows { rows = ranked }
    }

    // MARK: - The widget

    /// The top of the list, as Home shows it. Nothing before the first news.
    func publish(leaving: Bool = false) {
        guard let news else { return }
        func item(_ row: Row, _ kind: HomeSnapshot.Item.Kind, text: String?, until: Date? = nil) -> HomeSnapshot.Item {
            .init(id: row.id, kind: kind, title: row.displayTitle, text: text, place: row.place, machine: row.machine,
                  session: row.name, until: until)
        }
        // Unanswered, a change is gone after 10 minutes, a question after a day.
        let confirms = confirms.map {
            HomeSnapshot.Item(id: "confirm/\($0.id)", kind: .confirm, title: "Confirm a change", text: $0.what,
                              until: Date(timeIntervalSince1970: Double($0.asked) + 600))
        }
        let asks = rows(in: .asks).map {
            item($0, .asks, text: $0.wants, until: $0.ask == nil ? nil : $0.active.addingTimeInterval(AgentRank.quietAfter))
        }
        let review = review.map {
            HomeSnapshot.Item(id: "review/\($0.id)", kind: .review, title: $0.title, text: $0.status.delivery, place: $0.project)
        }
        HomeSnapshot(
            updated: news,
            items: confirms + asks + review + rows(in: .working).map { item($0, .working, text: nil) }
                + rows(in: .done).map { item($0, .done, text: $0.said) },
            tasks: tasksForYou
        ).publish(leaving: leaving)
    }

    // MARK: - Opened

    /// The session was on the screen until now: what it said so far is read.
    /// Not when it opens: its row stays in its place under the finger.
    func markOpened(machine: String, name: String) {
        let id = machine + "/" + name
        opened[id] = .now
        // Old ones go: a day later the session is quiet anyway.
        opened = opened.filter { Date().timeIntervalSince($0.value) < 14 * 86400 }
        UserDefaults.standard.set(opened.mapValues(\.timeIntervalSince1970), forKey: Self.openedKey)
    }

    // MARK: - Questions

    /// The owner answered it, or it is not open any more.
    func settled(_ askID: String) { Self.answered.insert(askID) }

    /// "Not now": the question leaves the top; the agent's next one is back.
    func putAside(_ row: Row) {
        guard let ask = row.ask else { return }
        aside[row.id] = ask.id
        opened[row.id] = .now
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
