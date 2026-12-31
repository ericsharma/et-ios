import ETCore
import EtLink
import Foundation
import Security

// The only file that imports EtLink: its `Link` and `SessionInfo` clash
// with SwiftUI and ETCore.

/// A pairing link, read before the user confirms it.
struct PairingTicket: Sendable, Equatable {
    var hostName: String
    var endpointId: String
    var relayURL: String?
}

/// The app's one iroh endpoint, shared by all servers (PLAN-iroh §8.4).
/// Starting it takes seconds, so it starts at launch, in the background.
final class IrohLink: @unchecked Sendable {
    static let shared = IrohLink()

    private let lock = NSLock()
    private var link: Link?
    /// Shared by start() and every connect; a failed start is not kept.
    private let starting = SharedStart<Link> {
        let link = try await Link.start(secretKey: try DeviceKey.loadOrCreate(), relays: IrohLink.savedRelays)
        // PLAN-iroh §15: remember the paths that worked to each
        // machine, so the next launch tries them first.
        try? link.useSavedPaths(path: AppDirectory.url.appendingPathComponent("iroh-paths.json").path)
        return link
    }

    var isStarted: Bool { lock.withLock { link != nil } }

    /// Starts the endpoint if it isn't started or starting. `done` gets a
    /// line for the debug log.
    func start(done: (@Sendable (String) -> Void)? = nil) {
        Task {
            let began = Date()
            do {
                let link = try await started()
                done?(String(format: "iroh endpoint %@… started in %.1f s", String(link.endpointId().prefix(8)), Date().timeIntervalSince(began)))
            } catch {
                done?("iroh endpoint failed to start: \(error)")
            }
        }
    }

    /// What `relays()` said last, for the next start; empty: n0's. iOS keeps
    /// it in the App Group: the share extension starts its own link.
    private static let relaysKey = "etLinkRelays"
    private static var relayDefaults: UserDefaults {
        #if os(iOS)
        UserDefaults(suiteName: "group.xyz.ericsharma.et") ?? .standard
        #else
        .standard
        #endif
    }
    private static var savedRelays: [String] {
        relayDefaults.stringArray(forKey: relaysKey) ?? []
    }

    /// The relays this device uses (as saved; empty: n0's).
    var relays: [String] { Self.savedRelays }

    /// This device's endpoint id, once started.
    var endpointId: String? { lock.withLock { link?.endpointId() } }

    /// Saves the relays the link uses now. They follow the paired network.
    func saveRelays() async {
        guard let link = try? await started() else { return }
        Self.relayDefaults.set(await link.relays(), forKey: Self.relaysKey)
    }

    private func started() async throws -> Link {
        do {
            let link = try await starting.value()
            lock.withLock { self.link = link }
            return link
        } catch {
            throw Self.map(error)
        }
    }

    static func ticket(from url: String) throws -> PairingTicket {
        do {
            let info = try parseTicket(url: url)
            return PairingTicket(hostName: info.hostName, endpointId: info.endpointId, relayURL: info.relayUrl)
        } catch {
            throw map(error)
        }
    }

    /// Sends the pairing secret. One use: a second try with the same link fails.
    func pair(url: String, deviceName: String) async throws -> PairingTicket {
        let link = try await started()
        do {
            let paired = try await link.pair(url: url, deviceName: deviceName)
            await saveRelays()
            return PairingTicket(hostName: paired.hostName, endpointId: paired.endpointId, relayURL: paired.relayUrl)
        } catch {
            throw Self.map(error)
        }
    }

    /// This device's endpoint id, once the endpoint has started. A file push
    /// goes to the device record that has it (`endpoint_id`, etd 0.0.53).
    func endpointId() async throws -> String {
        try await started().endpointId()
    }

    func connect(endpointId: String, relayURL: String?) async throws -> IrohHost {
        let link = try await started()
        do {
            return IrohHost(try await link.connect(endpointId: endpointId, relayUrl: relayURL))
        } catch {
            throw Self.map(error)
        }
    }

    /// LinkError → HostError, so SessionController doesn't see EtLink types.
    static func map(_ error: any Error) -> any Error {
        guard let error = error as? LinkError else { return error }
        return switch error {
        case .NotPaired: HostError.notPaired
        case .Unreachable(let message): HostError.unreachable(message)
        case .Closed(let message): HostError.closed("Connection closed: \(message)")
        case .PairingRefused(let message): HostError.other("Pairing refused: \(message)")
        case .Remote(let message): HostError.other("etd: \(message)")
        case .Invalid(let message): HostError.other("Invalid: \(message)")
        case .Protocol(let message): HostError.other("Protocol error (update etd or E.T.?): \(message)")
        }
    }
}

/// A machine reached through etd over iroh.
final class IrohHost: @unchecked Sendable {
    private let host: RemoteHost

    init(_ host: RemoteHost) {
        self.host = host
    }

    /// "direct", "relay", or nil while there is no path.
    var pathLabel: String? {
        switch host.path().kind {
        case .direct: "direct"
        case .relay: "relay"
        case .none: nil
        }
    }

    func run(_ command: String) async throws -> (output: String, exitCode: Int) {
        let result = try await mapped { try await host.exec(script: command) }
        return (String(decoding: result.output, as: UTF8.self), Int(result.exitCode ?? -1))
    }

    /// Sends local files and folders to ~/etd-downloads on this machine
    /// (PLAN-files F3). `session`: the manymux session the paths are for.
    func sendFiles(_ paths: [String], session: String?,
                   progress: @escaping @Sendable (UInt64, UInt64) -> Void) async throws -> SentFiles {
        let delivered = try await mapped {
            try await host.sendFiles(paths: paths, session: session, progress: ProgressRelay(progress))
        }
        return SentFiles(paths: delivered.paths, typed: delivered.typed)
    }

    // MARK: - Agents (PLAN-multi-agent §4.1)

    /// The built-ins on this machine: `Request::Agents` (33). An etd older
    /// than f98347b does not know the request; then a script finds them.
    func agents() async throws -> [AgentOnMachine] {
        do {
            return try await host.agents()
        } catch LinkError.Protocol {
            return try await scriptedAgents()
        } catch LinkError.Remote(let message) where message.contains("does not know this request") {
            return try await scriptedAgents()
        } catch {
            throw IrohLink.map(error)
        }
    }

    /// The agent processes on this machine. No usage API is asked: only who
    /// runs where. nil: an older etd.
    func agentRuns() async throws -> [AgentRun]? {
        try await agentStatus(skipUsage: agentProfiles().map(\.id))?.processes.map {
            AgentRun(agent: $0.agent, sessionId: $0.sessionId, mmSession: $0.mmSession, state: $0.state, leaf: $0.leaf,
                     missing: $0.missing)
        }
    }

    /// Each agent's login, limits and processes on this machine
    /// (`Request::AgentStatus`, etd 0.0.49). `skipUsage`: the agents (profile
    /// ids) whose usage API it must not ask now. nil: an older etd.
    func agentStatus(skipUsage: [String]) async throws -> AgentStatus? {
        do {
            return try await host.agentStatus(skipUsage: skipUsage)
        } catch LinkError.Protocol {
            return nil
        } catch LinkError.Remote(let message) where message.contains("does not know this request") {
            return nil
        } catch {
            throw IrohLink.map(error)
        }
    }

    // MARK: - Live sessions (etd 006, plans/011)

    /// The agents here that report what they do now (`Agents`' `live`). nil:
    /// the etd there is too old for it; its agents work in their terminals.
    func liveSessions() async throws -> [Live.Session]? {
        try await mapped { try await host.liveSessions()?.map(Live.Session.init) }
    }

    /// The agents etd there can start without a terminal, and those it
    /// started (etd 007, plans/012). nil: the etd there is too old for it.
    /// Only a look: it starts nothing.
    func liveManaged() async throws -> Live.Managed? {
        try await mapped { try await host.liveManaged().map(Live.Managed.init) }
    }

    /// Starts an agent without a terminal, or goes on with one that ended:
    /// on the owner's tap only, never for a link or a restore. The same
    /// `start.id` again is the same start.
    func liveStart(_ start: Live.Start) async throws -> Live.Session {
        do {
            return Live.Session(try await host.liveStart(start: LiveStart(id: start.id, agent: start.agent, cwd: start.cwd,
                                                                          model: start.model, trustProject: start.trustProject,
                                                                          resume: start.resume)))
        } catch {
            throw Self.live(error)
        }
    }

    /// One session as it is now.
    func liveSnapshot(_ instance: String) async throws -> Live.Snapshot {
        do {
            return Live.Snapshot(try await host.liveSnapshot(instance: instance))
        } catch {
            throw Self.live(error)
        }
    }

    /// Follows a session. `after`: a feed of it that broke, to go on where
    /// that one was.
    func liveFollow(_ instance: String, after: LiveFollow?) async throws -> LiveFollow {
        do {
            return LiveFollow(try await host.liveFollow(instance: instance, after: after?.feed))
        } catch {
            throw Self.live(error)
        }
    }

    /// Sends `order` with this device's `id`; `again`: the same one, after no
    /// answer. How it stands after a few seconds at most.
    func liveCommand(instance: String, generation: UInt64, id: String, _ order: Live.Order, again: Bool) async throws -> Live.Command {
        do {
            return Live.Command(try await host.liveCommand(instance: instance, generation: generation, id: id,
                                                           command: LiveCommand(order), again: again))
        } catch {
            throw Self.live(error)
        }
    }

    /// EtLink's errors of the live requests, as the pages say them. Internal,
    /// as the conversions below: Tools/EtLinkAdapterTests checks them (Board #402).
    static func live(_ error: any Error) -> Live.Failure {
        switch error as? LiveError {
        case .Unsupported(let message): .unsupported(message)
        case .Gone(let message): .gone(message)
        case .Refused(let code, let message): .refused(code: code, message: message)
        case .Link(let error): .link((IrohLink.map(error) as? LocalizedError)?.errorDescription ?? "\(error)")
        case nil: .link((IrohLink.map(error) as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    /// `command -v` and the version command for each profile, as AG1's
    /// Agents script does. Only Claude's transcript and state are known.
    private func scriptedAgents() async throws -> [AgentOnMachine] {
        let profiles = agentProfiles()
        let answer = try await run(Self.agentsScript(profiles))
        var found: [String: String] = [:]
        for line in answer.output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].hasPrefix("agent:") else { continue }
            found[String(parts[0].dropFirst(6))] = String(parts[1])
        }
        let claudeFiles = answer.output.contains("claude-projects:yes")
        return profiles.map { profile in
            let version = found[profile.id].map(Self.versionNumber)
            let isClaude = profile.id == "claude"
            let transcript = isClaude && claudeFiles
            let hint: String? = if version == nil {
                "\(profile.name) is not installed here, or not on etd's PATH."
            } else if !isClaude {
                "E.T. can't read \(profile.name) transcripts or state yet (PLAN-multi-agent M2, M3)."
            } else if !transcript {
                "No Claude transcripts here yet (~/.claude/projects)."
            } else {
                nil
            }
            return AgentOnMachine(id: profile.id, version: version, path: nil, transcript: transcript,
                                  state: isClaude && version != nil ? "own" : "none",
                                  alerts: isClaude && version != nil, setupHint: hint)
        }
    }

    /// One `agent:<id>\t<version line>` per installed agent.
    nonisolated static func agentsScript(_ profiles: [AgentProfile]) -> String {
        var script = ""
        for profile in profiles {
            guard let exe = profile.launch.first else { continue }
            let args = profile.versionArgs.joined(separator: " ")
            script += "if command -v \(exe) >/dev/null 2>&1; then printf 'agent:\(profile.id)\\t%s\\n' \"$(\(exe) \(args) 2>/dev/null </dev/null | head -1)\"; fi\n"
        }
        script += "[ -d ~/.claude/projects ] && echo claude-projects:yes\n"
        return script
    }

    /// "2.1.4" from "2.1.4 (Claude Code)", "codex-cli 0.166.0", "grok 0.2.11 (3247ce8f833)".
    nonisolated static func versionNumber(_ line: String) -> String {
        let match = line.firstMatch(of: /\d+(\.\d+)+/)
        return match.map { String($0.output.0) } ?? line.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Shared files (PLAN-files §4.7)

    /// The files sent to this machine that are still there, newest first.
    func sharedFiles() async throws -> [SharedItem] {
        try await mapped { try await host.sharedFiles() }.map {
            SharedItem(machine: $0.machine, path: $0.path, name: $0.name, size: $0.size, isDir: $0.isDir,
                       from: $0.from, received: Date(timeIntervalSince1970: TimeInterval($0.received)), session: $0.session)
        }
    }

    /// Copies a shared file from this machine into the local folder `into`;
    /// returns its local path.
    func fetchFile(_ path: String, into folder: String,
                   progress: @escaping @Sendable (UInt64, UInt64) -> Void) async throws -> String {
        try await mapped { try await host.fetchFile(path: path, into: folder, progress: ProgressRelay(progress)) }
    }

    /// A shared file again: typed into `session` here (`to` = this
    /// machine), or sent from here to `to` and typed there.
    func shareFile(_ path: String, to machine: String, session: String?,
                   progress: @escaping @Sendable (UInt64, UInt64) -> Void) async throws -> SentFiles {
        let delivered = try await mapped {
            try await host.shareFile(path: path, to: machine, session: session, progress: ProgressRelay(progress))
        }
        return SentFiles(paths: delivered.paths, typed: delivered.typed)
    }

    func unshareFile(_ path: String) async throws {
        try await mapped { try await host.unshareFile(path: path) }
    }

    // MARK: - Files for this device (etd's Inbox, 0.0.53)

    /// The files that wait on this machine for this device, newest first.
    /// An etd before 0.0.53 answers an error.
    func inbox() async throws -> [InboxEntry] {
        try await mapped { try await host.inbox() }.map(InboxEntry.init)
    }

    /// Copies an inbox entry into the local folder `into` (as
    /// `<hash16>/<name>`); returns its local path. It waits on the machine
    /// until `done`.
    func fetchInbox(_ entry: InboxEntry, into folder: String,
                    progress: @escaping @Sendable (UInt64, UInt64) -> Void) async throws -> String {
        try await mapped { try await host.fetchInbox(item: entry.item, into: folder, progress: ProgressRelay(progress)) }
    }

    /// This device has the file `hash`, or does not want it: the machine
    /// forgets it. Also when it is gone there already.
    func done(hash: String) async throws {
        try await mapped { try await host.done(hash: hash) }
    }

    // MARK: - LAN pages (PLAN-lan L4)

    /// The LAN web pages this machine offers (`ETD_LAN_BOOKMARKS`). Empty:
    /// none set there.
    func lanBookmarks() async throws -> [LanPage] {
        try await mapped { try await host.lanBookmarks() }.map { LanPage(name: $0.name, url: $0.url) }
    }

    /// A TCP connection to `lanHost:port` on this machine's LAN, if its
    /// `ETD_FORWARD` allows it.
    /// Opens `port` of this machine's loopback for this device while
    /// manymux session `session` runs (`open`), or closes it (Board #452):
    /// until when (Unix seconds; 0: closed). An etd up to 0.0.52 refuses it.
    func localPort(session: String, port: UInt16, open: Bool) async throws -> UInt64 {
        try await mapped { try await host.localPort(session: session, port: port, open: open) }
    }

    func connectLan(_ lanHost: String, port: UInt16) async throws -> LanPipe {
        LanPipe(try await mapped { try await host.connectLan(host: lanHost, port: port) })
    }

    /// One Board request (PLAN-board): JSON in, JSON out (`BoardReply`).
    func board(_ json: String) async throws -> String {
        try await mapped { try await host.board(json: json) }
    }

    /// One Board op; an `error` reply throws.
    func board(_ op: BoardOp) async throws -> BoardReply {
        let json = try await board(op.json)
        let reply = try JSONDecoder().decode(BoardReply.self, from: Data(json.utf8))
        if reply.reply == "error" { throw BoardError(message: reply.error ?? "The Board said no") }
        return reply
    }

    /// Watch for this (Board #353): one op of etd's `watch` on this
    /// machine; an `error` reply throws. An etd up to 0.0.53 does not know
    /// the request: an error that says so.
    func watch(_ op: WatchOp) async throws -> WatchReply {
        let json = try await mapped { try await host.watch(json: op.json) }
        let reply = try JSONDecoder().decode(WatchReply.self, from: Data(json.utf8))
        if reply.reply == "error" { throw HostError.other(reply.error ?? "The machine said no") }
        return reply
    }

    /// What `folder` of this machine's manymux session `session` has changed
    /// (Board #448): not committed yet, or since the session began. An etd
    /// up to 0.0.52 does not know it: an error.
    /// The tokens of the archive's transcripts since `since` (Unix seconds),
    /// by project, model, agent and machine; with `task`, only its sessions
    /// (Board #451). An archive up to etd 0.0.52 refuses it.
    func logbookUsage(since: UInt64, task: UInt32?) async throws -> TokenReport {
        try TokenReport.decode(try await mapped { try await host.logbookUsage(since: since, task: task) })
    }

    func folderChanges(session: String, folder: String, sinceStart: Bool) async throws -> FolderChanges {

        let json = try await mapped { try await host.folderChanges(session: session, folder: folder, sinceStart: sinceStart) }
        return try JSONDecoder().decode(FolderChanges.self, from: Data(json.utf8))
    }

    /// Types the owner's answer into an agent's session on this machine and
    /// sends it. False: the agent has moved on from the question `askID`,
    /// and nothing was typed.
    func answer(session: String, askID: String, text: String) async throws -> Bool {
        try await mapped { try await host.answer(session: session, askId: askID, text: text) }
    }

    func close() async {
        host.close()
    }

    /// Returns when the connection closes, with the reason.
    func waitClosed() async -> any Error {
        IrohLink.map(await host.closed())
    }

    // MARK: - manymux (PLAN-manymux §3; `machine: nil` = the hub)

    /// The hub's own host name, as etd reports it.
    func hostName() async throws -> String {
        try await mapped { try await host.hello(app: AppInfo.buildLabel) }.hostName
    }

    /// The other machines the hub watches.
    func machines() async throws -> [String] {
        try await mapped { try await host.machines() }
    }

    func mmList(machine: String?) async throws -> [MmSessionInfo] {
        try await mapped { try await host.mmList(machine: machine) }.map {
            MmSessionInfo(name: $0.name, title: AgentProfile.title(terminal: $0.title, command: $0.command),
                          command: $0.command, attached: Int($0.attached),
                          idleSecs: Int($0.idleSecs), bells: Int($0.bells), started: Int($0.started),
                          cols: Int($0.cols), rows: Int($0.rows))
        }
    }

    /// Starts a session; returns the name it got. `command` empty = login
    /// shell; `folder` nil = the home folder, else a full path.
    func mmSpawn(machine: String?, name: String?, command: [String], folder: String? = nil, cols: Int, rows: Int) async throws -> String {
        let spec = MmSpawn(name: name, command: command, cwd: folder, cols: UInt16(clamping: cols), rows: UInt16(clamping: rows))
        return try await mapped { try await host.mmSpawn(machine: machine, spec: spec) }
    }

    func mmKill(machine: String?, name: String) async throws {
        try await mapped { try await host.mmKill(machine: machine, name: name) }
    }

    func mmRename(machine: String?, name: String, to newName: String) async throws {
        try await mapped { try await host.mmRename(machine: machine, name: name, to: newName) }
    }

    func mmAttach(machine: String?, name: String, cols: Int, rows: Int, history: Int, readOnly: Bool) async throws -> MmAttachHandle {
        let attachment = try await mapped {
            try await host.mmAttach(machine: machine, name: name, cols: UInt16(clamping: cols), rows: UInt16(clamping: rows),
                                    history: UInt32(clamping: history), readOnly: readOnly)
        }
        return MmAttachHandle(attachment)
    }

    /// Screens for thumbnails and instant paints; `names` empty = all.
    func mmPeek(machine: String?, names: [String]) async throws -> [MmScreen] {
        try await mapped { try await host.mmPeek(machine: machine, names: names) }.map {
            MmScreen(name: $0.name, cols: Int($0.cols), rows: Int($0.rows), bytes: Array($0.screen.utf8))
        }
    }

    /// `run`, on another machine (through ssh from the hub).
    func run(_ script: String, on machine: String) async throws -> (output: String, exitCode: Int) {
        let result = try await mapped { try await host.execOn(machine: machine, script: script) }
        return (String(decoding: result.output, as: UTF8.self), Int(result.exitCode ?? -1))
    }

    func mmEvents() async throws -> MmEventFeed {
        MmEventFeed(try await mapped { try await host.mmEvents() })
    }

    // MARK: - The etd network (PLAN-network §4.7)

    /// Every machine and device; the network key's signature is checked in EtLink.
    func network() async throws -> NetInfo {
        let info = try await mapped { try await host.network() }
        await IrohLink.shared.saveRelays()
        return NetInfo(name: info.name, key: info.key, members: info.members.map {
            NetMember($0)
        }, archive: info.archive)
    }

    /// An `et://pair` link, valid 10 minutes, one use. `machine`: for
    /// `etd join <link>` on a new machine; else a phone or tablet.
    func invite(machine: Bool) async throws -> String {
        try await mapped { try await host.invite(machine: machine) }
    }

    /// "E.T. is open" for `seconds` (at most 120): no pushes from this machine until then.
    func foreground(seconds: Int) async throws {
        try await mapped { try await host.foreground(seconds: UInt32(clamping: seconds)) }
    }

    // MARK: - Logbook (PLAN-logbook §4.5; on the archive machine)

    /// Every recorded Claude session; `since`: changed after (unix seconds, 0 = all).
    func logbookSessions(since: UInt64) async throws -> [LogbookSession] {
        try await mapped { try await host.logbookSessions(since: since) }.map {
            LogbookSession(key: LogbookKey($0.key), mmSession: $0.mmSession, cwd: $0.cwd, repo: $0.repo, branch: $0.branch,
                           status: $0.status, first: Date(timeIntervalSince1970: TimeInterval($0.first)),
                           last: Date(timeIntervalSince1970: TimeInterval($0.last)), bytes: $0.bytes,
                           previous: $0.previous, paused: $0.paused, title: $0.title)
        }
    }

    /// A transcript's lines from byte `from`: the stored ones, then live.
    func logbookFollow(_ key: LogbookKey, from: UInt64) async throws -> LogbookFeed {
        LogbookFeed(try await mapped { try await host.logbookFollow(key: key.link, from: from) })
    }

    /// Do not record (D2): the session's machine stops sending its transcript.
    func logbookPause(machine: String, mmSession: String, paused: Bool) async throws {
        try await mapped { try await host.logbookPause(machine: machine, mmSession: mmSession, paused: paused) }
    }

    /// The report JSON (§4.4 + "id", "taken"). `refresh`: make a new one
    /// (1–3 min), with progress (stage, done, total).
    func logbookReport(refresh: Bool, progress: @escaping @Sendable (String, Int, Int) -> Void) async throws -> String {
        try await mapped { try await host.report(refresh: refresh, progress: ReportRelay(progress)) }
    }

    /// Overview JSON (PLAN-logbook-v2 §4.5): a headline, the last thing
    /// asked and said, per transcript changed at or after `since`.
    func logbookOverview(since: UInt64) async throws -> [LogbookOverviewEntry] {
        try LogbookOverviewEntry.decode(try await mapped { try await host.logbookOverview(since: since) })
    }

    /// Friction signals (PLAN-logbook-v2 §4.3) of each transcript changed
    /// at or after `since`: all of that transcript's, not only the new ones.
    func logbookSignals(since: UInt64) async throws -> [LogbookSignal] {
        try LogbookSignal.decode(try await mapped { try await host.logbookSignals(since: since) })
    }

    /// A page of the turns that have every word of `query` (etd's
    /// `LogSearch`); `cursor`: the last page's `next`. An etd before 0.0.53
    /// does not know it: an error.
    func logbookSearch(query: String, cursor: String?) async throws -> LogbookSearchPage {
        try LogbookSearchPage.decode(try await mapped { try await host.logbookSearch(query: query, limit: 0, cursor: cursor) })
    }

    /// The owner accepts or edits a grouping (one §4.4 proposal, as JSON).
    func logbookGrouping(_ changeJSON: String) async throws {
        try await mapped { try await host.grouping(changeJson: changeJSON) }
    }

    /// The meta agent's findings JSON (PLAN-logbook-v2 §4.3). `refresh`: a
    /// new run, with progress (stage, done, total).
    func meta(refresh: Bool, progress: @escaping @Sendable (String, Int, Int) -> Void) async throws -> String {
        try await mapped { try await host.meta(refresh: refresh, progress: ReportRelay(progress)) }
    }

    /// The owner's decision on a finding or proposal (JSON, plan §8 B6).
    func metaDecision(_ json: String) async throws {
        try await mapped { try await host.metaDecision(decisionJson: json) }
    }

    /// This machine's allow-listed agent files, with their content (A3).
    func agentConfig() async throws -> [AgentFile] {
        try AgentFile.decode(try await mapped { try await host.agentConfig() })
    }

    /// Writes an allow-listed agent file on this machine if its sha256 is
    /// still `base`; returns the backup's path (empty: no old file).
    func configWrite(path: String, base: String, content: String) async throws -> String {
        try await mapped { try await host.configWrite(path: path, base: base, content: content) }
    }

    /// Writes the selection as Markdown on the archive, sends it to
    /// `machine` and types its path into `session`.
    func logbookSend(_ selection: LogbookSelection, to machine: String, session: String) async throws -> SentFiles {
        let selection = LogSelection(selection)
        let delivered = try await mapped {
            try await host.logbookSend(selection: selection, to: machine, session: session, progress: ProgressRelay { _, _ in })
        }
        return SentFiles(paths: delivered.paths, typed: delivered.typed)
    }
}

extension LogbookKey {
    fileprivate init(_ key: LogKey) {
        self.init(machine: key.machine, sessionId: key.sessionId)
    }

    fileprivate var link: LogKey { LogKey(machine: machine, sessionId: sessionId) }
}

/// A followed transcript (EtLink's `LogStream`).
final class LogbookFeed: @unchecked Sendable {
    private let stream: LogStream

    init(_ stream: LogStream) {
        self.stream = stream
    }

    /// The next whole lines and the byte offset after them; `live`: the
    /// stored part is all read. Waits for new lines.
    func next() async throws -> (offset: UInt64, lines: [String], live: Bool) {
        let chunk = try await mapped { try await stream.next() }
        return (chunk.offset, chunk.lines, chunk.live)
    }

    /// Stops the follow on the archive.
    func close() {
        stream.close()
    }
}

/// A followed live session (EtLink's `LiveFeed`).
final class LiveFollow: @unchecked Sendable {
    fileprivate let feed: LiveFeed

    fileprivate init(_ feed: LiveFeed) { self.feed = feed }

    /// The next state; waits for a change. nil: the session has ended.
    func next() async throws -> Live.Update? {
        do {
            return try await feed.next().map(Live.Update.init)
        } catch {
            throw IrohHost.live(error)
        }
    }

    /// Stops the follow on both sides.
    func close() { feed.close() }
}

private func date(ms: UInt64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

// EtLink's generated live types as ETCore's. Not fileprivate: the adapter
// suite (Tools/EtLinkAdapterTests, Board #402) runs these very conversions.

extension Live.Session {
    init(_ s: LiveSession) {
        self.init(instance: s.instance, generation: s.generation, agent: s.agent, pid: s.pid, mmSession: s.mmSession,
                  sessionId: s.sessionId, state: s.state, can: s.can, withheld: s.withheld, managed: s.managed)
    }
}

extension Live.Source {
    init(_ s: LiveSource) { self.init(sessionId: s.sessionId, entry: s.entry, leaf: s.leaf) }
}

extension Live.Managed {
    init(_ m: LiveManaged) {
        self.init(agent: m.agent, ready: m.ready, why: m.why, sessions: m.sessions.map {
            Live.ManagedSession(name: $0.name, sessionId: $0.sessionId, cwd: $0.cwd, source: $0.source.map(Live.Source.init),
                                leaf: $0.leaf, state: $0.state, instance: $0.instance, resumable: $0.resumable,
                                trustProject: $0.trustProject, started: Date(timeIntervalSince1970: Double($0.started)),
                                ended: $0.ended.map { Date(timeIntervalSince1970: Double($0)) })
        })
    }
}

extension Live.Command {
    init(_ c: LiveCommandState) {
        self.init(id: c.id, by: c.by, kind: c.kind, state: c.state, why: c.why, aborted: c.aborted, at: date(ms: c.at))
    }
}

extension Live.Update {
    init(_ u: LiveUpdate) {
        self.init(snapshot: Live.Snapshot(u.snapshot), closed: u.closed.map { Live.Closed(id: $0.id, how: $0.how) }, fresh: u.fresh)
    }
}

extension LiveCommand {
    init(_ order: Live.Order) {
        self = switch order {
        case .prompt(let text): .prompt(text: text)
        case .steer(let text): .steer(text: text)
        case .followUp(let text): .followUp(text: text)
        case .stop: .stop
        case .answer(let question, let choice): .answer(question: question, choice: UInt32(max(0, choice)))
        case .answerText(let question, let text): .answerText(question: question, text: text)
        case .dismiss(let question): .dismiss(question: question)
        case .setModel(let model): .setModel(model: model)
        case .setThinking(let level): .setThinking(level: level)
        case .fork(let entry): .fork(entry: entry)
        case .close: .close
        }
    }
}

extension Live.Snapshot {
    init(_ s: LiveSnapshot) {

        self.init(
            machine: s.machine, session: Live.Session(s.session), cwd: s.cwd, aborted: s.aborted, failed: s.failed,
            source: s.source.map(Live.Source.init), leaf: s.leaf, model: s.model,
            context: s.context, window: s.window, pending: s.pending, dialog: s.dialog,
            text: s.text.map { Live.Text(id: $0.id, text: $0.text, skipped: $0.skipped, done: $0.done, entry: $0.entry) },
            tools: s.tools.map {
                Live.Tool(id: $0.id, name: $0.name, title: $0.title, state: $0.state, lines: $0.lines, started: date(ms: $0.started),
                          ended: $0.ended.map(date(ms:)))
            },
            questions: s.questions.map {
                Live.Question(id: $0.id, origin: $0.origin, title: $0.title, text: $0.text, choices: $0.choices,
                              input: $0.input.map { Live.Input(placeholder: $0.placeholder, prefill: $0.prefill, lines: $0.lines) },
                              expires: date(ms: $0.expires))
            },
            commands: s.commands.map(Live.Command.init), thinking: s.thinking, levels: s.levels,
            models: s.models.map { Live.Model(id: $0.id, name: $0.name, provider: $0.provider, window: $0.window) },
            forks: s.forks.map { Live.ForkPoint(entry: $0.entry, text: $0.text) },
            total: s.total.map { Live.Total(input: $0.input, output: $0.output, cacheRead: $0.cacheRead, cacheWrite: $0.cacheWrite) },
            notice: s.notice.map { Live.Notice(level: $0.level, text: $0.text, at: date(ms: $0.at)) })
    }
}

extension LogSelection {
    init(_ selection: LogbookSelection) {
        self = switch selection {
        case .turns(let key, let ids): .turns(key: key.link, turnIds: ids)
        case .reportSection(let report, let project): .reportSection(reportId: report, projectId: project)
        // One proposal needs an archive after 0.0.52; an older one refuses it.
        case .finding(let run, let finding, let proposal): .finding(runId: run, findingId: finding, proposalId: proposal)
        }
    }
}

struct NetMember: Sendable, Equatable, Identifiable {
    var endpointId: String
    var name: String
    /// A machine runs etd and has sessions; otherwise a phone or tablet.
    var isMachine: Bool
    /// Someone's the owner helps (`etd manage`): never the hub's stand-in
    /// (docs/SECURITY.md, plans/005). From the signed network document.
    var managed: Bool
    /// The machine's own relays; empty on n0's.
    var relayUrls: [String]
    var id: String { endpointId }
}

extension NetMember {
    init(_ m: NetworkMember) {
        self.init(endpointId: m.endpointId, name: m.name, isMachine: m.isMachine, managed: m.managed, relayUrls: m.relayUrls)
    }

    /// As a machine that may stand in for the hub (plans/005).
    var peer: HubPeer { HubPeer(endpointId: endpointId, name: name, relays: relayUrls, isMachine: isMachine, managed: managed) }
}

struct NetInfo: Sendable, Equatable {
    var name: String
    var key: String
    var members: [NetMember]
    /// The machines that keep the Logbook, first = the one to use (PLAN-logbook D6).
    var archive: [String] = []
}

/// A manymux session, as `mmList` reports it.
struct MmSessionInfo: Sendable, Equatable, Identifiable {
    var name: String
    /// What the program says it is doing (its terminal title).
    var title: String
    var command: String
    var attached: Int
    var idleSecs: Int
    var bells: Int
    var started: Int
    var cols: Int
    var rows: Int
    var id: String { name }
}

/// A session's screen from `mmPeek`: bytes that paint `cols` x `rows`.
struct MmScreen: Sendable {
    var name: String
    var cols: Int
    var rows: Int
    var bytes: [UInt8]
}

/// What a manymux event says happened.
enum MmEventKindInfo: Sendable, Equatable {
    case bell, notify(title: String, body: String), titleChanged(String), exited(Int), started
}

struct MmEventInfo: Sendable, Equatable {
    /// A host name; the hub's own name for the hub.
    var machine: String
    var session: String
    var title: String
    var kind: MmEventKindInfo
    var attached: Int

    init(_ event: MmEvent) {
        machine = event.machine
        session = event.session
        title = event.title
        attached = Int(event.attached)
        kind = switch event.kind {
        case .bell: .bell
        case .notify(let title, let body): .notify(title: title, body: body)
        case .titleChanged(let title): .titleChanged(Manymux.cleanTitle(title))
        case .exited(let code): .exited(Int(code))
        case .started: .started
        }
    }
}

/// Output of an attached manymux session.
enum MmOut: Sendable {
    /// Terminal bytes; the first after attaching repaints the screen.
    case data([UInt8])
    /// Scrollback, before the first `data`.
    case history([UInt8])
    /// The whole screen again: reset, then feed.
    case resync([UInt8])
    /// The size the session took.
    case size(cols: Int, rows: Int)
    case event(MmEventInfo)
    case renamed(name: String?, refused: String?)
    case exit(Int)
}

/// One attached manymux session (its own stream).
final class MmAttachHandle: @unchecked Sendable {
    private let attachment: MmAttachment

    init(_ attachment: MmAttachment) {
        self.attachment = attachment
    }

    var cols: Int { Int(attachment.cols()) }
    var rows: Int { Int(attachment.rows()) }

    func next() async throws -> MmOut {
        switch try await mapped({ try await attachment.next() }) {
        case .data(let bytes): .data(Array(bytes))
        case .history(let bytes): .history(Array(bytes))
        case .resync(let bytes): .resync(Array(bytes))
        case .size(let cols, let rows): .size(cols: Int(cols), rows: Int(rows))
        case .event(let event): .event(MmEventInfo(event))
        case .renamed(let name, let refused): .renamed(name: name, refused: refused)
        case .exit(let code): .exit(Int(code))
        }
    }

    func write(_ bytes: [UInt8]) async throws {
        try await mapped { try await attachment.write(bytes: Data(bytes)) }
    }

    func resize(cols: Int, rows: Int) async throws {
        try await mapped { try await attachment.resize(cols: UInt16(clamping: cols), rows: UInt16(clamping: rows)) }
    }

    func rename(to name: String) async throws {
        try await mapped { try await attachment.rename(to: name) }
    }

    /// `kind`: the file extension (png, jpg, gif, webp).
    func paste(kind: String, bytes: Data) async throws {
        try await mapped { try await attachment.paste(kind: kind, bytes: bytes) }
    }

    /// Leaves the session running.
    func detach() async {
        await attachment.detach()
    }
}

/// The hub's manymux event feed (all machines).
final class MmEventFeed: @unchecked Sendable {
    private let events: MmEvents

    init(_ events: MmEvents) {
        self.events = events
    }

    func next() async throws -> MmEventInfo {
        MmEventInfo(try await mapped { try await events.next() })
    }

    func close() async {
        await events.close()
    }
}

/// A bookmark of a machine's Browser page list.
struct LanPage: Sendable, Hashable, Identifiable {
    let name: String
    let url: String
    var id: String { url }
}

/// One TCP connection on a machine's LAN (EtLink's `LanStream`).
final class LanPipe: @unchecked Sendable {
    private let stream: LanStream

    init(_ stream: LanStream) {
        self.stream = stream
    }

    /// Up to 64 KiB from the LAN side; empty: it closed.
    func read() async throws -> Data {
        try await mapped { try await stream.read() }
    }

    func write(_ bytes: Data) async throws {
        try await mapped { try await stream.write(bytes: bytes) }
    }

    /// No more bytes from here; `read` goes on until the LAN side closes.
    func finish() async {
        await stream.finish()
    }
}

/// EtLink's `SharedFile`: a file or folder sent to a machine.
struct SharedItem: Sendable, Hashable, Identifiable {
    /// The network's name for the machine it is on.
    var machine: String
    var path: String
    var name: String
    var size: UInt64
    var isDir: Bool
    /// Who sent it (member name).
    var from: String
    var received: Date
    /// The session it was typed into, if any.
    var session: String?
    var id: String { machine + ":" + path }
}

extension InboxEntry {
    /// EtLink's `InboxItem`; `sent` is Unix seconds there.
    init(_ item: InboxItem) {
        self.init(hash: item.hash, machine: item.machine, name: item.name, size: item.size, isDir: item.isDir,
                  sent: Date(timeIntervalSince1970: TimeInterval(item.sent)))
    }

    /// Back, for `fetchInbox`.
    var item: InboxItem {
        InboxItem(hash: hash, machine: machine, name: name, size: size, isDir: isDir,
                  sent: UInt64(max(0, sent.timeIntervalSince1970.rounded())))
    }
}

/// EtLink's `Delivered`: the top-level paths in ~/etd-downloads on the
/// machine, and whether etd typed them into the session.
struct SentFiles: Sendable {
    var paths: [String]
    var typed: Bool
}

// MARK: - "E.T. is open": et-notify skips pushes meanwhile (iOS and Mac)

extension IrohHost {
    /// "E.T. is open" for 60 s; an etd without `Foreground` gets the
    /// heartbeat file instead.
    func markOpen() async {
        do {
            try await foreground(seconds: 60)
        } catch {
            guard !Task.isCancelled else { return }
            _ = try? await run(Self.heartbeatTouchScript)
        }
    }

    /// No longer open: pushes resume at once.
    func markClosed() async {
        try? await foreground(seconds: 0)
        _ = try? await run(Self.heartbeatClearScript)
    }

    private static let heartbeatTouchScript = "mkdir -p ~/.local/state/et-notify && touch ~/.local/state/et-notify/foreground"
    private static let heartbeatClearScript = "rm -f ~/.local/state/et-notify/foreground"
}

/// `SendProgress` as a closure.
private final class ProgressRelay: SendProgress {
    private let update: @Sendable (UInt64, UInt64) -> Void

    init(_ update: @escaping @Sendable (UInt64, UInt64) -> Void) {
        self.update = update
    }

    func onProgress(done: UInt64, total: UInt64) {
        update(done, total)
    }
}

/// `ReportProgress` as a closure.
private final class ReportRelay: ReportProgress {
    private let update: @Sendable (String, Int, Int) -> Void

    init(_ update: @escaping @Sendable (String, Int, Int) -> Void) {
        self.update = update
    }

    func onProgress(stage: String, done: UInt32, total: UInt32) {
        update(stage, Int(done), Int(total))
    }
}

private func mapped<T>(_ body: () async throws -> T) async throws -> T {
    do {
        return try await body()
    } catch {
        throw IrohLink.map(error)
    }
}

/// The device's iroh key: 32 bytes in the Keychain, this device only,
/// readable after the first unlock (PLAN-iroh §6.2). One key for all machines.
///
/// macOS: the data-protection keychain (the file-based login keychain asks
/// "allow access?" after every update). It needs a provisioning profile,
/// which a Developer ID build doesn't have: then the key is a 0600 file
/// in the app's own Application Support folder.
enum DeviceKey {
    private static let service = "xyz.ericsharma.et.iroh-key"
    private static let account = "default"

    /// iOS: the app and its share extension use one key, in the Keychain
    /// group `<team>.xyz.ericsharma.et` (the app's own default group, so the
    /// key made before the extension existed is found). Unsigned builds
    /// have no team prefix: then the default group.
    private static var accessGroup: String? {
        #if os(iOS)
        guard let group = Bundle.main.infoDictionary?["ETKeychainGroup"] as? String,
              !group.hasPrefix("xyz.") else { return nil }
        return group
        #else
        return nil
        #endif
    }

    static func loadOrCreate() throws -> Data {
        #if os(macOS)
        do {
            return try keychainLoadOrCreate()
        } catch let error as KeychainError where error.status == errSecMissingEntitlement {
            return try fileLoadOrCreate()
        }
        #else
        return try keychainLoadOrCreate()
        #endif
    }

    #if os(macOS)
    private static func fileLoadOrCreate() throws -> Data {
        let url = AppDirectory.url.appendingPathComponent("iroh-key")
        if let data = try? Data(contentsOf: url), data.count == 32 { return data }
        let key = generateSecretKey()
        try key.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return key
    }
    #endif

    private static func keychainLoadOrCreate() throws -> Data {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, data.count == 32 { return data }
        guard status == errSecItemNotFound else { throw KeychainError(status: status) }
        let key = generateSecretKey()
        var add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: key,
        ]
        #if os(macOS)
        add[kSecUseDataProtectionKeychain as String] = true
        #endif
        if let accessGroup { add[kSecAttrAccessGroup as String] = accessGroup }
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
        return key
    }

    struct KeychainError: Error, CustomStringConvertible {
        let status: OSStatus
        var description: String { "Keychain error \(status)" }
    }
}
