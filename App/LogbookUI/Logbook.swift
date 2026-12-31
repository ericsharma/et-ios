import struct EtLink.AgentOnMachine
import ETCore
import Foundation
import Observation

/// The Logbook (PLAN-logbook §4.6), for the Mac sidebar and the iOS
/// Logbook screen: every recorded Claude session, the watcher's report,
/// and its grouping. It asks the archive machine only.
@MainActor @Observable
final class Logbook {
    private(set) var sessions: [LogbookSession] = []
    /// Second opinions this device asked for (Board #352): each turn with the
    /// session that answers it, kept after both end.
    private(set) var opinions = Logbook.savedOpinions()
    private(set) var report: LogbookReport?
    /// A Refresh in progress.
    private(set) var run: ReportRun?
    /// Why the last Refresh failed.
    private(set) var reportError: String?
    private(set) var loaded = false
    private(set) var error: String?
    /// Sessions with a Do not record change on the way.
    private(set) var pausing: Set<String> = []
    /// Do not record as this device shows it: from the tap, and not undone
    /// by a list the archive made before it (Board #396).
    private var switches = RecordingSwitches()
    /// The lists of sessions asked for, for `switches`.
    @ObservationIgnored private var lists = 0
    /// The last action's result, for a short notice.
    var notice: String?
    /// Per transcript: headline, asked, said (PLAN-logbook-v2 §4.5), by "machine/sessionId".
    private(set) var overview: [String: LogbookOverviewEntry] = [:]
    /// Friction signals (§4.3) per transcript, oldest first, by "machine/sessionId".
    private(set) var signals: [String: [LogbookSignal]] = [:]
    /// Each machine's agent processes (`AgentStatus`), by machine: which agent
    /// runs in a manymux session, and where Pi is in its session file.
    private(set) var runs: [String: [AgentRun]] = [:]
    /// Each machine's agents (`Agents`), by machine: whose transcripts its etd
    /// records (Pi's only with etd's extension).
    private(set) var installed: [String: [AgentOnMachine]] = [:]
    /// Each machine's live sessions (`Agents`' `live`, etd 0.0.52, plans/011),
    /// by machine: the agents that report what they do now.
    private(set) var live: [String: [Live.Session]] = [:]
    /// Each machine's managed sessions (`Agents`' `live.managed`, etd 007,
    /// plans/012), by machine: whether one can start there, and those that
    /// ran. None: an older etd.
    private(set) var managed: [String: Live.Managed] = [:]
    /// The Logbook window's place and open transcript (one window per app).
    var place: LogbookPlace = .now
    var selected: LogbookKey?
    /// The Archive's search field.
    var search = ""
    /// The cards of one agent only ("grok"); nil: every agent's.
    var agentFilter: String?
    /// `open` asks the window to show the transcript (an iPhone's stack
    /// starts at the places otherwise); the window clears it.
    var revealSelected = false
    /// A session to open once the list has it (`open(machine:mmSession:)`).
    @ObservationIgnored var pendingOpen: PendingOpen?
    /// The transcript the next `open(machine:mmSession:)` of its machine
    /// opens instead of the newest (a fork's original, plans/012).
    @ObservationIgnored var pendingTranscript: LogbookKey?
    /// ⌘I: machine, folder, ids of the open transcript.
    var inspector = false
    /// A turn the open transcript scrolls to once it has it (evidence links).
    var pendingTurn: LogbookTurnRef?
    /// The meta agent's findings.
    @ObservationIgnored private(set) var findings: LogbookFindings!
    /// The Archive's search in what was said (etd 0.0.53, Board #445).
    private(set) var textSearch = ArchiveSearch<LogbookSearchPage.Hit>()
    /// Where `searchText` asks instead of the archive: a debug build's
    /// `--logbook-search` answers from a file.
    @ObservationIgnored var searchPages: (@MainActor (_ query: String, _ cursor: String?) async throws -> LogbookSearchPage)?

    struct PendingOpen {
        var machine: String
        var mmSession: String
    }

    struct ReportRun: Equatable {
        var stage = "starting"
        var done = 0
        var total = 0
        var fraction: Double? { total > 0 ? Double(done) / Double(total) : nil }
    }

    @ObservationIgnored private let archive: @MainActor () -> IrohHost?
    @ObservationIgnored private let hosts: @MainActor () -> [String: IrohHost]
    @ObservationIgnored private let log: @MainActor (String) -> Void
    @ObservationIgnored private var lastList: UInt64 = 0
    /// When each machine was asked for its processes and its agents; an etd
    /// without `AgentStatus` is asked again after 10 minutes.
    @ObservationIgnored private var runsAsked: [String: Date] = [:]
    @ObservationIgnored private var installedAsked: [String: Date] = [:]
    /// Machines whose etd has no live sessions: asked again with the agents.
    @ObservationIgnored private var liveUnknown: Set<String> = []
    /// The managed conversations that ran live at the last ask of
    /// `managed`, by machine: another one (a start, an end, a fork) asks
    /// again.
    @ObservationIgnored private var managedSeen: [String: Set<String>] = [:]
    @ObservationIgnored private var askingRuns = false
    /// When the list came.
    @ObservationIgnored private var listed = Date.distantPast
    @ObservationIgnored private var loadingNews: Task<Bool, Never>?
    @ObservationIgnored private var lastOverview: UInt64 = 0
    @ObservationIgnored private var overviewFailed = false
    @ObservationIgnored private var lastSignals: UInt64 = 0
    @ObservationIgnored private var signalsFailed = false
    /// Reloads of the list since the launch: every `LogbookSync.fullEvery`-th
    /// asks from 0, so what retention deleted goes (plans/009).
    @ObservationIgnored private var reloads = 0
    /// Failures in a row of the list, the overview or the signals.
    @ObservationIgnored private var failuresInARow = 0
    /// Three failures in a row: why, in a line. The lists keep their last
    /// good answer meanwhile.
    private(set) var syncProblem: String?
    /// The archive the cursors came from: another one starts from 0.
    @ObservationIgnored private var cursorHost: ObjectIdentifier?
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    /// Suggestions sent by acceptAll (a reload must not send them twice).
    @ObservationIgnored private var accepting: Set<LogbookReport.Proposal> = []
    @ObservationIgnored private var reportTask: Task<Void, Never>?

    /// `hosts`: every machine connected directly (Apply writes on each).
    init(archive: @escaping @MainActor () -> IrohHost?, hosts: @escaping @MainActor () -> [String: IrohHost],
         log: @escaping @MainActor (String) -> Void) {
        self.archive = archive
        self.hosts = hosts
        self.log = log
        findings = LogbookFindings(archive: archive, hosts: hosts, log: log,
                                   notify: { [weak self] in self?.notice = $0 })
    }

    // MARK: - Second opinions (Board #352)

    private static let opinionsKey = "logbook.secondOpinions"

    private static func savedOpinions() -> SecondOpinion.Links {
        UserDefaults.standard.data(forKey: opinionsKey).flatMap { try? JSONDecoder().decode(SecondOpinion.Links.self, from: $0) }
            ?? SecondOpinion.Links()
    }

    func addOpinion(_ link: SecondOpinion.Link) {
        opinions.add(link)
        resolveOpinions()
        saveOpinions()
    }

    /// Each new session's transcript, once the list has it.
    private func resolveOpinions() {
        guard opinions.all.contains(where: { $0.target == nil }) else { return }
        let recorded = sessions.map {
            SecondOpinion.Recorded(key: $0.key.id, machine: $0.key.machine, mmSession: $0.mmSession, first: $0.first)
        }
        if opinions.resolve(recorded) { saveOpinions() }
    }

    private func saveOpinions() {
        if let data = try? JSONEncoder().encode(opinions) { UserDefaults.standard.set(data, forKey: Self.opinionsKey) }
    }

    // MARK: - Sessions

    /// The session list again every 5 s, while any caller's task runs (the
    /// Logbook window and each main window): one loop for all of them.
    func watch() async {
        watchers += 1
        if watchTask == nil { watchTask = Task { await poll() } }
        // Returns when the caller's task is cancelled.
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        watchers -= 1
        if watchers == 0 {
            watchTask?.cancel()
            watchTask = nil
        }
    }

    private func poll() async {
        if report == nil { await loadReport() }
        var tick = 1
        while !Task.isCancelled {
            // The Mac's sidebar asks for it as well (AgentFeed).
            if Date().timeIntervalSince(listed) > 4 { await reloadNews() }
            await reloadSignals()
            // The last run every minute: a nightly or another device's run
            // is applied here too.
            if !findings.loaded || tick % 12 == 0 { await findings.load() }
            // The nightly report shows up without a restart.
            if tick % 12 == 0, run == nil { await loadReport() }
            tick += 1
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// The list and the overview. False: not both came. One request at a
    /// time: who asks meanwhile waits for that one.
    @discardableResult
    func reloadNews() async -> Bool {
        if let loadingNews { return await loadingNews.value }
        let task = Task {
            async let runs: Void = reloadRuns()
            await reload()
            let news = await reloadOverview() && error == nil
            await runs
            return news
        }
        loadingNews = task
        defer { loadingNews = nil }
        return await task.value
    }

    /// The overview entries changed since the last call. An etd without
    /// the API leaves `overview` empty: the cards fall back to the title.
    @discardableResult
    func reloadOverview() async -> Bool {
        guard let host = archive(), sameArchive(host) else { return false }
        let since = lastOverview
        // The list's cursor, read before: the archive's clock, no gap.
        let next = lastList
        do {
            let entries = try await host.logbookOverview(since: since)
            lastOverview = next
            if since == 0 { log("Logbook: overview: \(entries.count) entries") }
            // From 0 it is complete: a transcript that is gone goes from the cards.
            let merged = LogbookSync.merged(overview, Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last }), since: since)
            if merged != overview { overview = merged }
            answered()
            return true
        } catch {
            if !overviewFailed { log("Logbook: overview: \(Self.describe(error))") }
            overviewFailed = true
            failed(error)
            return false
        }
    }

    func reload() async {
        guard let host = archive() else {
            error = "No archive machine connected"
            return
        }
        reloads += 1
        if !sameArchive(host) {
            cursorHost = ObjectIdentifier(host)
            (lastList, lastOverview, lastSignals) = (0, 0, 0)
        } else if LogbookSync.isFull(reload: reloads) {
            // etd's retention deletes transcripts; a later cursor names no deletion.
            (lastList, lastOverview, lastSignals) = (0, 0, 0)
        }
        let since = lastList
        lists += 1
        let request = lists
        do {
            let list = try await host.logbookSessions(since: since)
            // Same mm session = same switch: paused when any of its rows is.
            var paused: [String: [String: Bool]] = [:]
            for session in list where !session.mmSession.isEmpty {
                let any = paused[session.key.machine]?[session.mmSession] ?? false
                paused[session.key.machine, default: [:]][session.mmSession] = any || session.paused
            }
            var next = switches
            next.listed(paused, request: request)
            if next != switches { switches = next }
            // The newest `last` (the archive's clock); `>=` sends that row again.
            lastList = list.map { UInt64($0.last.timeIntervalSince1970) }.max().map { max($0, since) } ?? since
            // `since` > 0 lists only the sessions that changed.
            var merged = since == 0 ? [:] : Dictionary(uniqueKeysWithValues: sessions.map { ($0.key, $0) })
            for session in list { merged[session.key] = session }
            let sorted = merged.values.sorted { $0.last > $1.last }
            if sorted != sessions { sessions = sorted }
            resolveOpinions()
            listed = .now
            error = nil
            answered()
        } catch {
            self.error = Self.describe(error)
            failed(error)
        }
        loaded = true
        if let pending = pendingOpen, error == nil { open(machine: pending.machine, mmSession: pending.mmSession) }
    }

    private func sameArchive(_ host: IrohHost) -> Bool {
        cursorHost == ObjectIdentifier(host)
    }

    private func answered() {
        failuresInARow = 0
        syncProblem = nil
    }

    private func failed(_ error: any Error) {
        failuresInARow += 1
        if failuresInARow >= 3 { syncProblem = "The archive didn't answer: \(Self.describe(error))" }
    }

    func session(_ key: LogbookKey) -> LogbookSession? {
        sessions.first { $0.key == key }
    }

    // MARK: - Agent processes (et-ios 010)

    /// Each machine's processes: every 5 s where an agent is at a branch of
    /// its file (Pi) or etd cannot say which, else every minute; its agents
    /// every 10 minutes. Its live sessions with them, where a Pi runs or one
    /// did; an etd without them only with the agents.
    func reloadRuns(now: Date = .now) async {
        guard !askingRuns else { return }
        askingRuns = true
        defer { askingRuns = false }
        let due = hosts().filter { machine, _ in
            let often = runs[machine]?.contains { $0.leaf != nil || $0.missing.contains("branch") } == true
            return runsAsked[machine].map { now.timeIntervalSince($0) >= (often ? 4 : 60) } ?? true
        }
        await withTaskGroup(of: (String, Result<[AgentRun]?, any Error>, [AgentOnMachine]?, Result<[Live.Session]?, any Error>?).self) { group in
            for (machine, host) in due {
                runsAsked[machine] = now
                let inventory = installedAsked[machine].map { now.timeIntervalSince($0) >= 600 } ?? true
                if inventory { installedAsked[machine] = now }
                let asksLive = inventory || !liveUnknown.contains(machine)
                    && (runs[machine]?.contains { $0.agent == "pi" } == true || live[machine]?.isEmpty == false)
                group.addTask {
                    let found: Result<[AgentRun]?, any Error>
                    do {
                        found = .success(try await host.agentRuns())
                    } catch {
                        found = .failure(error)
                    }
                    var sessions: Result<[Live.Session]?, any Error>?
                    if asksLive {
                        do {
                            sessions = .success(try await host.liveSessions())
                        } catch {
                            sessions = .failure(error)
                        }
                    }
                    return (machine, found, inventory ? try? await host.agents() : nil, sessions)
                }
            }
            for await (machine, found, agents, sessions) in group {
                switch sessions {
                case .success(let sessions?):
                    liveUnknown.remove(machine)
                    if live[machine] != sessions { live[machine] = sessions }
                case .success(nil):
                    // An etd before 0.0.52.
                    liveUnknown.insert(machine)
                    if live[machine] != nil { live[machine] = nil }
                case .failure:
                    // No answer now: the last list stays, so a message to a
                    // live agent does not go to its terminal after a blip.
                    break
                case nil:
                    break
                }
                switch found {
                case .success(let found?):
                    if runs[machine] != found { runs[machine] = found }
                case .success(nil):
                    // An etd before 0.0.49: Pi's branch is its last line's.
                    if runs[machine] != nil { runs[machine] = nil }
                    runsAsked[machine] = now.addingTimeInterval(540)
                case .failure:
                    // No answer now: what it said is old.
                    if runs[machine] != nil { runs[machine] = nil }
                }
                if let agents, installed[machine] != agents { installed[machine] = agents }
            }
        }
        // Managed sessions: with the agents, and when one starts, ends or
        // forks.
        for (machine, _) in due where !liveUnknown.contains(machine) {
            let running = Set((live[machine] ?? []).filter { $0.managed != nil }.map { $0.name + "/" + $0.sessionId })
            if installedAsked[machine] == now || managedSeen[machine] != running { await reloadManaged(machine) }
        }
        // Machines that left.
        let hosts = hosts()
        if runs.keys.contains(where: { hosts[$0] == nil }) { runs = runs.filter { hosts[$0.key] != nil } }
        if live.keys.contains(where: { hosts[$0] == nil }) { live = live.filter { hosts[$0.key] != nil } }
        if managed.keys.contains(where: { hosts[$0] == nil }) { managed = managed.filter { hosts[$0.key] != nil } }
    }

    /// Asks `machine` for its live sessions now, and its managed ones: after
    /// a start, a resume or a close from this device.
    func reloadLive(_ machine: String) async {
        guard let host = hosts()[machine] else { return }
        do {
            if let sessions = try await host.liveSessions() {
                liveUnknown.remove(machine)
                if live[machine] != sessions { live[machine] = sessions }
            }
        } catch {
            log("Live \(machine): \(Logbook.describe(error))")
        }
        await reloadManaged(machine)
    }

    /// Asks `machine` for its managed sessions now: the + sheet, a page of
    /// one that ended, and when the live list shows another one. Only a
    /// look: it starts nothing.
    func reloadManaged(_ machine: String) async {
        guard let host = hosts()[machine] else { return }
        managedSeen[machine] = Set((live[machine] ?? []).filter { $0.managed != nil }.map { $0.name + "/" + $0.sessionId })
        do {
            let found = try await host.liveManaged()
            if managed[machine] != found { managed[machine] = found }
        } catch {
            // No answer now: the last list stays.
            log("Managed \(machine): \(Logbook.describe(error))")
        }
    }

    /// The machine's own connection, for its live sessions.
    func host(_ machine: String) -> IrohHost? { hosts()[machine] }

    /// The live session in a manymux session, or the managed one of that
    /// name, now. nil: none reports there (an older etd, an agent without
    /// it, no agent, or a managed one that ended).
    func live(machine: String, mmSession: String) -> Live.Session? {
        guard !mmSession.isEmpty else { return nil }
        return live[machine]?.first { $0.name == mmSession }
    }

    /// The machines' managed sessions that run now, by machine: Home lists
    /// them beside the manymux sessions.
    func runningManaged() -> [(machine: String, session: Live.Session)] {
        live.flatMap { machine, sessions in sessions.filter { $0.managed != nil }.map { (machine, $0) } }
    }

    /// The owner said Do not record for this manymux session here: its live
    /// text is not shown either, from the tap on, also before the archive
    /// or etd hears of it.
    func isPaused(machine: String, mmSession: String) -> Bool {
        switches.isPaused(machine: machine, mmSession: mmSession)
    }

    /// Goes up with each change of `isPaused` there: live words asked for
    /// before it are old (`LiveWithholding`).
    func recordingRevision(machine: String, mmSession: String) -> Int {
        switches.revision(machine: machine, mmSession: mmSession)
    }

    /// The process of the transcript `key`.
    func run(_ key: LogbookKey) -> AgentRun? {
        guard !key.sessionId.isEmpty else { return nil }
        return runs[key.machine]?.first { $0.sessionId == key.sessionId }
    }

    /// The branch of the transcript `key` to read (Pi's); nil: the last
    /// line's.
    func branch(_ key: LogbookKey) -> String? { run(key)?.branch }

    /// The agent that etd says runs in a manymux session: a process of it
    /// there, else that session's live transcript. nil: etd does not say.
    func agent(machine: String, mmSession: String) -> String? {
        guard !mmSession.isEmpty else { return nil }
        if let run = runs[machine]?.first(where: { $0.mmSession == mmSession }) { return run.agent }
        return sessions.first { $0.key.machine == machine && $0.mmSession == mmSession && $0.isLive }.flatMap { agent($0.key) }
    }

    /// etd records `agent`'s transcripts on `machine`, and this app reads
    /// them: etd's reader knows the agent, and the machine's agents say
    /// so (Pi: with etd's extension). Not asked yet: as the reader says.
    func records(_ agent: String, on machine: String) -> Bool {
        guard EtLinkTurns.reads(agent) else { return false }
        guard let installed = installed[machine] else { return true }
        return installed.first { $0.id == agent }?.transcript == true
    }

    func session(id: String) -> LogbookSession? {
        sessions.first { $0.id == id }
    }

    /// The signals of the transcripts changed since the last call; each
    /// one's list replaces the old one. Empty until etd has A2.
    func reloadSignals() async {
        guard let host = archive(), sameArchive(host) else { return }
        let since = lastSignals
        let next = lastList
        do {
            let found = try await host.logbookSignals(since: since)
            lastSignals = next
            if since == 0 { log("Logbook: signals: " + Dictionary(grouping: found, by: \.key).map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", ")) }
            let fresh = Dictionary(grouping: found, by: \.key).mapValues { $0.sorted { $0.time < $1.time } }
            let merged = LogbookSync.merged(signals, fresh, since: since)
            if merged != signals { signals = merged }
            answered()
        } catch {
            if !signalsFailed { log("Logbook: signals: \(Self.describe(error))") }
            signalsFailed = true
            failed(error)
        }
    }

    // MARK: - Search in what was said

    /// The first page of the turns that have every word of `text`. Any
    /// error, also of an archive before 0.0.53, leaves the search in what
    /// etd lists about each transcript (`cards(.archive, search:)`).
    func searchText(_ text: String) async {
        guard textSearch.start(text) else { return }
        await askText(cursor: nil)
    }

    /// The page after the hits.
    func searchMore() async {
        guard let cursor = textSearch.next, textSearch.more() else { return }
        await askText(cursor: cursor)
    }

    private func askText(cursor: String?) async {
        let query = textSearch.query
        do {
            let page = try await (searchPages ?? archiveSearch)(query, cursor)
            textSearch.received(query: query, cursor: cursor, hits: page.hits, next: page.next)
        } catch {
            log("Logbook: search: \(Self.describe(error))")
            textSearch.failed(query: query, error: Self.describe(error))
        }
    }

    private func archiveSearch(_ query: String, _ cursor: String?) async throws -> LogbookSearchPage {
        guard let host = archive() else { throw HostError.other("No archive machine connected") }
        return try await host.logbookSearch(query: query, cursor: cursor)
    }

    // MARK: - Do not record

    func setPaused(_ session: LogbookSession, _ paused: Bool) {
        guard let host = archive(), !session.mmSession.isEmpty else {
            notice = "Only sessions that run in manymux can be paused"
            return
        }
        pausing.insert(session.id)
        log("Logbook: \(paused ? "do not record" : "record") \(session.label)")
        let machine = session.key.machine, mmSession = session.mmSession
        switches.want(paused, machine: machine, mmSession: mmSession)
        Task {
            defer { pausing.remove(session.id) }
            do {
                try await host.logbookPause(machine: machine, mmSession: mmSession, paused: paused)
                switches.confirmed(paused, machine: machine, mmSession: mmSession, lists: lists)
                // Same mm session = same switch, for every transcript in it.
                for i in sessions.indices where sessions[i].key.machine == machine && sessions[i].mmSession == mmSession {
                    sessions[i].paused = paused
                }
                notice = paused ? "\(session.label) is not recorded" : "\(session.label) is recorded again"
            } catch {
                switches.failed(paused, machine: machine, mmSession: mmSession)
                notice = "Do not record failed: \(Self.describe(error))"
            }
        }
    }

    // MARK: - Report

    /// The last report, without making a new one.
    func loadReport() async {
        guard let host = archive() else { return }
        do {
            let last = try LogbookReport.decode(try await host.logbookReport(refresh: false) { _, _, _ in })
            // "id": null = no report yet.
            guard !last.id.isEmpty else { return }
            if last != report { report = last }
            acceptAll()
        } catch {
            // No report yet: the Refresh button makes the first.
        }
    }

    /// Makes a new report (1–3 min); a second click while it runs does nothing.
    func refreshReport() {
        guard reportTask == nil else { return }
        guard let host = archive() else {
            notice = "No archive machine connected"
            return
        }
        run = ReportRun()
        reportError = nil
        log("Logbook: refresh report")
        reportTask = Task {
            defer {
                run = nil
                reportTask = nil
            }
            do {
                let json = try await host.logbookReport(refresh: true) { stage, done, total in
                    Task { @MainActor in
                        if self.run != nil { self.run = ReportRun(stage: stage, done: done, total: total) }
                    }
                }
                report = try LogbookReport.decode(json)
                acceptAll()
                await reload()
            } catch {
                log("Logbook: report failed: \(error)")
                reportError = Self.describe(error)
                notice = "Report failed: \(Self.describe(error))"
            }
        }
    }

    // MARK: - Grouping

    /// Grouping suggestions are not reviewed: each one is accepted as it
    /// comes. Rename and Move stay as edits.
    private func acceptAll() {
        for proposal in report?.proposals ?? [] where !accepting.contains(proposal) {
            accepting.insert(proposal)
            // A failed accept is sent again with the next report load.
            sendGrouping(["decision": "accept", "kind": proposal.kind, "detail": proposal.detail, "why": proposal.why],
                         failed: { self.accepting.remove(proposal) }) {
                $0.proposals.removeAll { $0 == proposal }
            }
        }
    }

    func rename(project id: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        sendGrouping(["decision": "edit", "kind": "rename", "project": id, "name": name]) { report in
            if let i = report.projects.firstIndex(where: { $0.id == id }) { report.projects[i].name = name }
        }
    }

    /// Moves a session to a project (`project` nil: out of every project).
    func move(session key: String, to project: String?) {
        sendGrouping(["decision": "edit", "kind": "move", "key": key, "to": project ?? ""]) { report in
            var role = "Moved here by the owner"
            for i in report.projects.indices {
                if let old = report.projects[i].sessions.first(where: { $0.key == key }) { role = old.role }
                report.projects[i].sessions.removeAll { $0.key == key }
            }
            // etd drops a project with no sessions left.
            report.projects.removeAll { $0.sessions.isEmpty && $0.id != project }
            report.unassigned.removeAll { $0 == key }
            if let project, let i = report.projects.firstIndex(where: { $0.id == project }) {
                report.projects[i].sessions.append(.init(key: key, role: role))
            } else {
                report.unassigned.append(key)
            }
        }
    }

    /// Sends one change; on success, shows it in the report at once (the
    /// next report has it as a fixed choice).
    private func sendGrouping(_ change: [String: String], failed: @escaping () -> Void = {},
                              apply: @escaping (inout LogbookReport) -> Void) {
        guard let host = archive() else {
            failed()
            notice = "No archive machine connected"
            return
        }
        let data = (try? JSONSerialization.data(withJSONObject: change, options: [.sortedKeys])) ?? Data()
        let json = String(decoding: data, as: UTF8.self)
        log("Logbook: grouping \(json)")
        Task {
            do {
                try await host.logbookGrouping(json)
                if var report {
                    apply(&report)
                    self.report = report
                }
            } catch {
                failed()
                notice = "Grouping failed: \(Self.describe(error))"
            }
        }
    }

    // MARK: - Send to session

    func send(_ selection: LogbookSelection, to machine: String, session: String) {
        guard let host = archive() else {
            notice = "No archive machine connected"
            return
        }
        log("Logbook: send \(selection) to \(machine)/\(session)")
        notice = "Sending to \(machine)/\(session)…"
        Task {
            do {
                let sent = try await host.logbookSend(selection, to: machine, session: session)
                notice = sent.typed ? "Typed into \(machine)/\(session)" : "Sent to \(machine): \(sent.paths.joined(separator: " "))"
            } catch {
                notice = "Send failed: \(Self.describe(error))"
            }
        }
    }

    // MARK: - Transcripts

    /// The transcript's size now, for `LogbookTranscript.start`.
    func bytes(_ key: LogbookKey) -> UInt64 { session(key)?.bytes ?? 0 }

    /// The agent that writes it (an agent profile's id); nil until the
    /// overview has it.
    func agent(_ key: LogbookKey) -> String? { overview[key.id]?.agent }

    func transcript(_ key: LogbookKey) -> LogbookTranscript {
        LogbookTranscript(key: key, agent: agent(key), readers: EtLinkTurns.reader, archive: archive, log: log)
    }

    /// A Board task for anyone, through the Board's machine; its number,
    /// or nil from an etd that does not say it.
    func addTask(title: String, body: String, project: String?) async throws -> UInt32? {
        guard let host = archive() else { throw HostError.other("Not connected to the Board's machine") }
        let reply = try await host.board(.add(title: title, body: body, forWho: "anyone", project: project))
        log("Logbook: Board task \(reply.task.map { "#\($0.id)" } ?? "added"): \(title)")
        return reply.task?.id
    }

    nonisolated static func describe(_ error: any Error) -> String {
        guard let error = error as? HostError else { return String(describing: error) }
        return switch error {
        case .notPaired: "not paired"
        case .unreachable(let text), .closed(let text), .other(let text): text
        }
    }
}

extension LogbookFeed: TranscriptFeed {}

extension IrohHost: TranscriptSource {
    func follow(_ key: LogbookKey, from: UInt64) async throws -> any TranscriptFeed { try await logbookFollow(key, from: from) }
}
