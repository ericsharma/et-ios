import ETCore
import Foundation
import Observation

/// The Logbook (PLAN-logbook §4.6), for the Mac sidebar and the iOS
/// Logbook screen: every recorded Claude session, the watcher's report,
/// and its grouping. It asks the archive machine only.
@MainActor @Observable
final class Logbook {
    private(set) var sessions: [LogbookSession] = []
    private(set) var report: LogbookReport?
    /// A Refresh in progress.
    private(set) var run: ReportRun?
    /// Why the last Refresh failed.
    private(set) var reportError: String?
    private(set) var loaded = false
    private(set) var error: String?
    /// Sessions with a Do not record change on the way.
    private(set) var pausing: Set<String> = []
    /// The last action's result, for a short notice.
    var notice: String?
    /// Per transcript: headline, asked, said (PLAN-logbook-v2 §4.5), by "machine/sessionId".
    private(set) var overview: [String: LogbookOverviewEntry] = [:]
    /// Friction signals (§4.3) per transcript, oldest first, by "machine/sessionId".
    private(set) var signals: [String: [LogbookSignal]] = [:]
    /// The Logbook window's place and open transcript (one window per app).
    var place: LogbookPlace = .now
    var selected: LogbookKey?
    /// The cards of one agent only ("grok"); nil: every agent's.
    var agentFilter: String?
    /// `open` asks the window to show the transcript (an iPhone's stack
    /// starts at the places otherwise); the window clears it.
    var revealSelected = false
    /// A session to open once the list has it (`open(machine:mmSession:)`).
    @ObservationIgnored var pendingOpen: PendingOpen?
    /// ⌘I: machine, folder, ids of the open transcript.
    var inspector = false
    /// A turn the open transcript scrolls to once it has it (evidence links).
    var pendingTurn: LogbookTurnRef?
    /// The meta agent's findings.
    @ObservationIgnored private(set) var findings: LogbookFindings!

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
    @ObservationIgnored private let log: @MainActor (String) -> Void
    @ObservationIgnored private var lastList: UInt64 = 0
    /// When the list came.
    @ObservationIgnored private var listed = Date.distantPast
    @ObservationIgnored private var loadingNews: Task<Bool, Never>?
    @ObservationIgnored private var lastOverview: UInt64 = 0
    @ObservationIgnored private var overviewFailed = false
    @ObservationIgnored private var lastSignals: UInt64 = 0
    @ObservationIgnored private var signalsFailed = false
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
        self.log = log
        findings = LogbookFindings(archive: archive, hosts: hosts, log: log,
                                   notify: { [weak self] in self?.notice = $0 })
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
            await reload()
            return await reloadOverview() && error == nil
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
            var merged = overview
            for entry in entries { merged[entry.key] = entry }
            if merged != overview { overview = merged }
            return true
        } catch {
            if !overviewFailed { log("Logbook: overview: \(Self.describe(error))") }
            overviewFailed = true
            return false
        }
    }

    func reload() async {
        guard let host = archive() else {
            error = "No archive machine connected"
            return
        }
        if !sameArchive(host) {
            cursorHost = ObjectIdentifier(host)
            (lastList, lastOverview, lastSignals) = (0, 0, 0)
        }
        let since = lastList
        do {
            let list = try await host.logbookSessions(since: since)
            // The newest `last` (the archive's clock); `>=` sends that row again.
            lastList = list.map { UInt64($0.last.timeIntervalSince1970) }.max().map { max($0, since) } ?? since
            // `since` > 0 lists only the sessions that changed.
            var merged = since == 0 ? [:] : Dictionary(uniqueKeysWithValues: sessions.map { ($0.key, $0) })
            for session in list { merged[session.key] = session }
            let sorted = merged.values.sorted { $0.last > $1.last }
            if sorted != sessions { sessions = sorted }
            listed = .now
            error = nil
        } catch {
            self.error = Self.describe(error)
        }
        loaded = true
        if let pending = pendingOpen, error == nil { open(machine: pending.machine, mmSession: pending.mmSession) }
    }

    private func sameArchive(_ host: IrohHost) -> Bool {
        cursorHost == ObjectIdentifier(host)
    }

    func session(_ key: LogbookKey) -> LogbookSession? {
        sessions.first { $0.key == key }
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
            var merged = signals
            for (key, list) in Dictionary(grouping: found, by: \.key) { merged[key] = list.sorted { $0.time < $1.time } }
            if merged != signals { signals = merged }
        } catch {
            if !signalsFailed { log("Logbook: signals: \(Self.describe(error))") }
            signalsFailed = true
        }
    }

    // MARK: - Do not record

    func setPaused(_ session: LogbookSession, _ paused: Bool) {
        guard let host = archive(), !session.mmSession.isEmpty else {
            notice = "Only sessions that run in manymux can be paused"
            return
        }
        pausing.insert(session.id)
        log("Logbook: \(paused ? "do not record" : "record") \(session.label)")
        Task {
            defer { pausing.remove(session.id) }
            do {
                try await host.logbookPause(machine: session.key.machine, mmSession: session.mmSession, paused: paused)
                // Same mm session = same switch, for every transcript in it.
                for i in sessions.indices where sessions[i].key.machine == session.key.machine && sessions[i].mmSession == session.mmSession {
                    sessions[i].paused = paused
                }
                notice = paused ? "\(session.label) is not recorded" : "\(session.label) is recorded again"
            } catch {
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
        LogbookTranscript(key: key, agent: agent(key), archive: archive, log: log)
    }

    nonisolated static func describe(_ error: any Error) -> String {
        guard let error = error as? HostError else { return String(describing: error) }
        return switch error {
        case .notPaired: "not paired"
        case .unreachable(let text), .closed(let text), .other(let text): text
        }
    }
}

/// One transcript, followed live: lines from the archive, parsed into turns.
@MainActor @Observable
final class LogbookTranscript {
    let key: LogbookKey
    /// Whose lines: an agent profile's id; nil: as they look.
    let agent: String?
    private(set) var turns: [Transcript.Turn] = []
    /// A /compact summary's uuid → the turn it is folded into. etd's
    /// signals name the summary as their turn (Transcript.parse does).
    private(set) var aliases: [String: String] = [:]
    private(set) var loading = true
    private(set) var error: String?
    /// The loaded part starts here; earlier turns load on request, 3 MB at a time.
    private(set) var startOffset: UInt64 = 0
    /// "Load earlier" is running; the shown turns stay until it is done.
    private(set) var loadingEarlier = false
    /// `turns` has all that is stored, and follows what comes.
    private(set) var complete = false

    /// Bytes a view loads first, and per "Load earlier" (sessions reach 75 MB+).
    static let tail: UInt64 = 3 * 1024 * 1024

    @ObservationIgnored private let archive: @MainActor () -> IrohHost?
    @ObservationIgnored private let log: @MainActor (String) -> Void
    @ObservationIgnored private var lines: [String] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var feed: LogbookFeed?
    @ObservationIgnored private var parsing = false
    @ObservationIgnored private var dirty = false
    /// The stored part is all read (a chunk said `live`).
    @ObservationIgnored private var caughtUp = false
    /// The byte after the last line read.
    @ObservationIgnored private var next: UInt64 = 0
    /// Bytes loaded first, and per "Load earlier".
    @ObservationIgnored private let tail: UInt64
    /// Load earlier until the first turn has its prompt.
    @ObservationIgnored private let wantsPrompt: Bool

    /// `tail`: smaller for a page that opens on a phone away from home.
    init(key: LogbookKey, agent: String?, tail: UInt64 = LogbookTranscript.tail, wantsPrompt: Bool = true,
         archive: @escaping @MainActor () -> IrohHost?, log: @escaping @MainActor (String) -> Void) {
        self.key = key
        self.agent = agent
        self.tail = tail
        self.wantsPrompt = wantsPrompt
        self.archive = archive
        self.log = log
    }

    var isPartial: Bool { startOffset > 0 }

    /// Follows from the last `tail` bytes of a `size`-byte transcript.
    func start(size: UInt64) {
        follow(from: size > tail ? size - tail : 0, keep: false)
    }

    /// Goes on after `stop` or a lost connection, from the last line read.
    func resume(size: UInt64) {
        guard task == nil else { return }
        guard !lines.isEmpty, !loadingEarlier else { return start(size: size) }
        follow(from: next, keep: true, more: true)
    }

    /// 3 MB more before the loaded part.
    func loadEarlier() {
        guard startOffset > 0, !loadingEarlier else { return }
        follow(from: earlier, keep: true)
    }

    func stop() {
        task?.cancel()
        task = nil
        feed?.close()
        feed = nil
        caughtUp = false
        complete = false
    }

    private var earlier: UInt64 { startOffset > tail ? startOffset - tail : 0 }

    /// `keep`: show the current turns until the new follow has read its
    /// stored part (no jump back to a half-loaded list). `more`: the lines
    /// go after the ones that are here.
    private func follow(from offset: UInt64, keep: Bool, more: Bool = false) {
        stop()
        if !more {
            startOffset = offset
            lines = []
        }
        loadingEarlier = keep && !more
        if !keep {
            turns = []
            loading = true
        }
        error = nil
        log("Logbook: follow \(key.id) from \(offset)")
        task = Task {
            guard let host = archive() else {
                error = "No archive machine connected"
                task = nil
                loading = false
                loadingEarlier = false
                return
            }
            do {
                let feed = try await host.logbookFollow(key, from: offset)
                guard !Task.isCancelled else {
                    feed.close()
                    return
                }
                self.feed = feed
                while !Task.isCancelled {
                    let chunk = try await feed.next()
                    guard !Task.isCancelled else { return }
                    // The archive starts at the next whole line: its offset is the real start.
                    if lines.isEmpty, chunk.lines.first != nil, chunk.offset >= startOffset {
                        startOffset = Transcript.start(of: chunk.lines, end: chunk.offset)
                    }
                    lines += chunk.lines
                    next = chunk.offset
                    if chunk.live { caughtUp = true }
                    if !chunk.lines.isEmpty || chunk.live { reparse() }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.feed = nil
                self.task = nil
                self.complete = false
                self.error = Logbook.describe(error)
                log("Logbook: follow \(key.id) failed: \(error)")
                loading = false
                loadingEarlier = false
            }
        }
    }

    /// Claude's summary after /compact is not a prompt the owner typed: its
    /// turn goes into the one before (or is dropped at the start).
    nonisolated static func foldCompactSummaries(_ turns: [Transcript.Turn], lines: [String]) -> ([Transcript.Turn], [String: String]) {
        var summaries = Set<String>()
        for line in lines where line.contains(#""isCompactSummary":true"#) {
            if let range = line.range(of: #""uuid":"[^"]+""#, options: .regularExpression) {
                summaries.insert(String(line[range].dropFirst(8).dropLast()))
            }
        }
        guard !summaries.isEmpty else { return (turns, [:]) }
        var folded: [Transcript.Turn] = []
        var aliases: [String: String] = [:]
        for turn in turns {
            guard summaries.contains(turn.id) else {
                folded.append(turn)
                continue
            }
            guard var last = folded.popLast() else { continue }
            aliases[turn.id] = last.id
            let shift = last.tools.count
            last.tools += turn.tools
            last.parts += turn.parts.map {
                if case .tools(let range) = $0 { .tools(range.lowerBound + shift..<range.upperBound + shift) } else { $0 }
            }
            last.ended = turn.ended
            if !turn.reply.isEmpty { last.reply += (last.reply.isEmpty ? "" : "\n\n") + turn.reply }
            folded.append(last)
        }
        return (folded, aliases)
    }

    /// Parses off the main actor; chunks that come while it runs are
    /// parsed together after it.
    private func reparse() {
        guard !parsing else {
            dirty = true
            return
        }
        parsing = true
        let snapshot = lines
        let leading = startOffset > 0
        let agent = agent
        Task {
            let (parsed, aliases) = await Task.detached(priority: .userInitiated) {
                Self.foldCompactSummaries(Transcript.parse(lines: snapshot, leading: leading, agent: agent), lines: snapshot)
            }.value
            parsing = false
            if dirty {
                dirty = false
                reparse()
                return
            }
            // Load earlier: keep the old turns until the stored part is read.
            if loadingEarlier && !caughtUp { return }
            // A loaded part without a prompt (large tool output, such as
            // images): start 3 MB earlier.
            if caughtUp, startOffset > 0, !parsed.contains(where: { $0.id != Transcript.leadingTurnID || (!wantsPrompt && !$0.reply.isEmpty) }) {
                log("Logbook: \(key.id): no prompt after \(startOffset), loading more")
                follow(from: earlier, keep: loadingEarlier)
                return
            }
            if loading || loadingEarlier { log("Logbook: \(key.id): \(snapshot.count) lines, \(parsed.count) turns from \(startOffset)") }
            turns = parsed
            self.aliases = aliases
            complete = caughtUp
            loading = false
            loadingEarlier = false
        }
    }
}
