import struct EtLink.AgentProfile
import func EtLink.agentProfiles
import ETCore
import Foundation
import Observation
import UIKit

/// Opens `ComposeSheet` for a window, optionally with dictated text.
struct ComposeRequest: Identifiable {
    let id = UUID()
    let page: WindowPage
    let text: String
    /// The text came from dictation (the editor offers to learn names
    /// the user corrects).
    var dictated = false
    /// The text is the page's draft: a send clears it, page or terminal.
    var fromDraft = false

    /// The page's draft, in both modes (Board #213): a reply kept after the
    /// agent moved on is there when the session opens at its terminal.
    @MainActor static func draft(of page: WindowPage, in session: SessionController) -> ComposeRequest {
        ComposeRequest(page: page, text: session.reader.draft(of: page), fromDraft: true)
    }
}

/// A field over a session that sends one message: the compose sheet's, the
/// Copilot's draft. A send goes on when it closes (Board #343).
@MainActor @Observable
final class ComposeBox: Equatable {
    var field: MessageField
    @ObservationIgnored var pressEnter = true
    @ObservationIgnored var isOpen = true

    init(_ text: String) { field = MessageField(text) }

    nonisolated static func == (a: ComposeBox, b: ComposeBox) -> Bool { a === b }
}

/// One manymux session shown as a page.
@MainActor @Observable
final class WindowPage: Identifiable {
    let id: WindowID
    var name: String
    /// The session's program, e.g. "bash", "claude".
    var currentCommand: String
    var hasBell = false
    /// Keyboard dictation started here; showing "Edit first / Into terminal".
    var dictationPrompt = false
    @ObservationIgnored let terminal: TerminalHost
    /// The program's terminal title (Claude Code's current task).
    var title = ""
    /// Its live transcript, for the Read view. It stays while its machine is
    /// out of reach.
    var transcript: LogbookKey?
    /// Attached view-only (no typing, no resize).
    var readOnly = false
    /// The session the page shows.
    @ObservationIgnored let mm: MmPage?

    /// manymux: this device's nickname for the session, if any.
    var mmNickname: String? {
        mm.flatMap { Nicknames.shared.nickname(for: .session(machine: $0.machine, name: name)) }
    }

    /// The nickname, else the name.
    var displayName: String { mmNickname ?? name }

    /// A managed session's page (plans/012): etd runs it with no terminal,
    /// so this page never attaches, peeks or types.
    var isManaged: Bool { mm != nil && Live.isManaged(name) }

    init(mm: MmPage, id: WindowID, terminal: TerminalHost) {
        self.id = id
        name = mm.name
        currentCommand = ""
        self.terminal = terminal
        self.mm = mm
    }
}

/// The manymux side of a page: which session it shows, and its attachment
/// while it is the visible page (only that one is attached, so other
/// sessions keep their size for other devices).
@MainActor
final class MmPage {
    /// The machine's host name (the hub's own name for the hub).
    let machine: String
    var name: String
    var attachment: MmAttachHandle?
    /// Keys and composed messages, in order; while it attaches, they wait here.
    var input: SessionInput?
    var task: Task<Void, Never>?
    /// Changes on each attach, so a late answer from an old one is ignored.
    var generation: UUID?
    var sentSize: (cols: Int, rows: Int)?
    /// The size the session took (the smallest of its clients).
    var sessionSize: (cols: Int, rows: Int)?
    /// Attaches again after the stream closed, in a row.
    var retries = 0
    /// The full command line (key-row preset).
    var command = ""
    /// The last `mmPeek` screen, painted at once when the page opens.
    var peek: MmScreen?
    /// Attached, but no output yet: the peek stays on screen until then.
    var awaitingOutput = false
    /// Attached view-only as the page before the current one: its screen
    /// stays live, and it does not hold a shared session at this phone's
    /// size (plans/008).
    var watching = false

    init(machine: String, name: String) {
        self.machine = machine
        self.name = name
    }
}

/// Connects to one etd over iroh (the hub) and its network's machines,
/// and keeps one `WindowPage` per manymux session on any of them.
@MainActor @Observable
final class SessionController {
    enum State: Equatable {
        case connecting(String)
        case connected
        case failed(String)
        case disconnected
    }

    private(set) var server: ServerConfig
    private(set) var state: State = .connecting("Connecting…")
    /// Every session's page. On Home in the order of need; once a session is
    /// open the order stays (`AgentRank.ring`), and one that calls goes next.
    private(set) var windows: [WindowPage] = []
    /// Shells and old agents: not in the swipe.
    private var quietPages: Set<WindowID> = []
    /// The app was closed or in the background: the order of the pages is
    /// old, also with a session open. (A short network drop keeps it.)
    @ObservationIgnored private var ringIsOld = true
    /// Every session of every machine, ranked by who needs the owner.
    @ObservationIgnored private(set) lazy var feed = AgentFeed(logbook: logbook, archive: { [weak self] in self?.archiveHost() },
                                                               log: { [weak self] in self?.log.add($0) })
    /// The Logbook, for Home and the Logbook screen: one, so its lists and
    /// cursors stay warm between visits.
    @ObservationIgnored private(set) lazy var logbook = Logbook(
        archive: { [weak self] in self?.archiveHost() }, hosts: { [weak self] in self?.directHosts() ?? [:] },
        log: { [weak self] in self?.log.add($0) })
    /// A place to show over the session (a push, the widget, a link from
    /// another screen, plans/003): the session screen opens it.
    var requested: AppRoute?
    /// Which sessions show as a page, and the messages being written there.
    let reader = Reader()
    /// The terminal until the next visit: it waits at a menu there, or the
    /// owner was writing in it when the page came.
    var terminalVisit: WindowID?
    private(set) var openedAgain = 0
    /// Where + can start an agent.
    let projects = ProjectStore()
    /// What the next agent must do. It stays when the sheet closes, until
    /// that agent starts.
    let firstPrompt = Dictation()
    var currentWindowID: WindowID? {
        didSet {
            guard currentWindowID != oldValue else { return }
            // To the pinned session: the two change sides. Home: no pin.
            if currentWindowID == nil {
                pinnedWindowID = nil
            } else if currentWindowID == pinnedWindowID {
                pinnedWindowID = oldValue
            }
            markOpened(oldValue)
            // Beside the session the list shows it at once.
            feed.update(machines)
            keyWheelOpen = false
            // Switching windows closes select mode (its selection is
            // already on the clipboard, ready to paste in the new window).
            if let mode = selectMode, mode.page.id != currentWindowID {
                mode.page.terminal.view.clearSelection()
                selectMode = nil
            }
            clearBadges()
            terminalVisit = currentWindow.flatMap { waitsAtMenu($0) ? $0.id : nil }
            mmCurrentChanged()
            for page in windows where page.id != currentWindowID { page.terminal.dismissDictationPrompt() }
            // Keep the keyboard up across a switch if it was up. Over a page
            // it would still type into the old session.
            if let old = windows.first(where: { $0.id == oldValue }), old.terminal.view.isFirstResponder, let page = currentWindow {
                _ = isReading(page) ? old.terminal.view.resignFirstResponder() : page.terminal.view.becomeFirstResponder()
            }
        }
    }
    /// Set to open the compose editor.
    var composeRequest: ComposeRequest? {
        didSet { if composeRequest != nil { keyWheelOpen = false } }
    }
    var showNewWindow = false {
        didSet { if showNewWindow { keyWheelOpen = false } }
    }
    /// A second session beside the current one, on an iPad's full width
    /// (plans/008). It stays attached to type, at its own size.
    var pinnedWindowID: WindowID? {
        didSet { if pinnedWindowID != oldValue { pinnedChanged(from: oldValue) } }
    }
    /// The window is wide enough for two sessions (the view says).
    var canPin = false {
        didSet { if !canPin { pinnedWindowID = nil } }
    }
    /// Select mode for a window, while open.
    var selectMode: SelectModeRequest?
    /// The key row's ⋯ key wheel. Any other action closes it; only taps on
    /// its own keys keep it open.
    var keyWheelOpen = false

    func enterSelectMode(_ page: WindowPage, initial: String?) {
        keyWheelOpen = false
        selectMode = SelectModeRequest(page: page, initialSelection: initial)
    }
    /// The window whose bell just rang, for the in-app banner.
    private(set) var bellBanner: WindowPage?
    /// True between an unexpected disconnect and the next successful attach.
    private(set) var isReconnecting = false
    /// Key-row presets the user picked, by machine and session (SPEC §5.4).
    private var presetChoices = PresetChoices<KeyPreset>()

    @ObservationIgnored let log: DebugLog
    /// The hub: the etd this server names, or a peer that stands in while
    /// it sleeps (`hubEndpoint`).
    @ObservationIgnored private var connection: IrohHost?
    /// The endpoint of `connection`: the saved hub's, or a peer's. Never
    /// saved as the server's (plans/005 step 5).
    @ObservationIgnored private var hubEndpoint: HubFailover.Candidate?
    /// "via gmktec (trigkey is asleep)" while a peer stands in for the saved hub.
    private(set) var standIn: String?
    /// The network's machines that may stand in, from the last network.
    @ObservationIgnored private let peerStore = HubPeerStore(file: AppModel.peersURL)
    /// "direct" or "relay", for the ⋯ menu's footer.
    private(set) var pathLabel: String?
    @ObservationIgnored private var pathTask: Task<Void, Never>?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var terminalSize: (cols: Int, rows: Int)?
    @ObservationIgnored private var resizeTask: Task<Void, Never>?
    /// The pinned session's terminal's size (`pinnedWindowID`).
    @ObservationIgnored private var pinnedSize: (cols: Int, rows: Int)?
    @ObservationIgnored private var pinnedResizeTask: Task<Void, Never>?
    /// Set by `disconnect()` so a closed connection isn't treated as a
    /// lost one.
    @ObservationIgnored private var intentionalDisconnect = false
    /// The connect attempt that may connect; an old one closes what it
    /// connected, and its errors are ignored (Board #171).
    @ObservationIgnored private var runs = ConnectRuns()
    @ObservationIgnored private var reconnectStarted: Date?
    @ObservationIgnored private var reconnectAttempt = 0
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?

    // manymux (PLAN-manymux §3)
    /// The hub's own host name (trigkey).
    private(set) var hubName: String?
    /// The hub first, then the machines it watches.
    private(set) var machines: [MmMachine] = [] {
        didSet {
            for machine in machines where machine.error == nil && !machine.connecting {
                reader.keep(machine.sessions.map(\.name), on: machine.name)
            }
        }
    }
    /// The machine whose sessions are the pages (swipe moves among them).
    private(set) var mmMachine: String?
    /// A short message (session ended, rename refused).
    private(set) var mmNotice: String?
    /// Saved sessions not running (`mm checkpoint show` on the hub), for
    /// Home's Restore row; nil when none are missing.
    private(set) var mmMissing: (checkpoint: MmCheckpoint, sessions: [MmCheckpoint.Saved])?
    /// Closed on purpose (ended here, or hidden from the Restore row): not
    /// offered again while the checkpoint still lists them.
    @ObservationIgnored private var mmClosed: Set<String> = []
    @ObservationIgnored private var mmCheckpointUnread = false
    private(set) var mmRestoring = false
    /// What the last `mm checkpoint restore` printed, until dismissed.
    var mmRestoreOutput: String?
    @ObservationIgnored private var mmPages: [String: WindowPage] = [:]
    @ObservationIgnored private var nextMmID = 0
    /// Pages whose sessions are attached, the most recent last: the visible
    /// one and the one before (a swipe back is instant).
    @ObservationIgnored private var mmAttachedPages: [WindowPage] = []
    /// One event feed per machine connection: the hub's, and each network machine's.
    @ObservationIgnored private var mmEventFeeds: [String: MmEventFeed] = [:]
    @ObservationIgnored private var mmRefreshTask: Task<Void, Never>?
    /// What the pending refresh lists: every machine, or only these.
    @ObservationIgnored private var mmRefreshAll = false
    @ObservationIgnored private var mmRefreshNames: Set<String> = []

    // The etd network (PLAN-network §4.7, N5)
    /// The network from the hub's etd; nil until loaded, or if its etd has none.
    private(set) var network: NetInfo?
    private(set) var networkError: String?
    @ObservationIgnored private var networkLoaded: Date?
    /// The hub's host name (hello), which its node puts on its own events.
    @ObservationIgnored private var hubHostName: String?
    /// Network machines other than the hub, connected directly, by network name.
    @ObservationIgnored private var mmHosts: [String: IrohHost] = [:]
    /// A network machine's host name (hello), which its node puts on its own events.
    @ObservationIgnored private var mmHostNames: [String: String] = [:]
    /// Why a network machine is not connected.
    @ObservationIgnored private var mmHostErrors: [String: String] = [:]
    @ObservationIgnored private var mmConnecting: Set<String> = []
    @ObservationIgnored private var mmLastTry: [String: Date] = [:]
    /// When this device paired with the hub (confirmPairing): the network's
    /// other machines hear of it a moment later (NewDeviceRetry).
    private let pairedAt: Date?

    init(server: ServerConfig, log: DebugLog, pairedAt: Date? = nil) {
        self.server = server
        self.log = log
        self.pairedAt = pairedAt
        if let saved = UserDefaults.standard.dictionary(forKey: presetKey) as? [String: String] {
            presetChoices = PresetChoices(saved.compactMapValues(KeyPreset.init(rawValue:)))
        }
    }

    var isDisconnected: Bool {
        guard started else { return true }
        return switch state {
        case .disconnected, .failed: true
        default: false
        }
    }

    var currentWindow: WindowPage? {
        windows.first { $0.id == currentWindowID }
    }

    var pinnedWindow: WindowPage? {
        windows.first { $0.id == pinnedWindowID }
    }

    /// The current session, or the one pinned beside it.
    func isOnScreen(_ page: WindowPage) -> Bool {
        page.id == currentWindowID || page.id == pinnedWindowID
    }

    // MARK: - Connect

    /// It has connected, or tried to, since the launch.
    @ObservationIgnored private var started = false

    /// Connects, after it drops the current connection (if any). The window
    /// pages stay, so nothing flashes; their content is restored in place.
    func reconnect() {
        reconnectTask?.cancel()
        if started { closeConnection() }
        started = true
        intentionalDisconnect = false
        state = .connecting(isReconnecting ? "Reconnecting…" : "Connecting to \(server.host)…")
        let run = runs.start()
        tasks.append(Task { await self.run(run) })
    }

    /// Backoff after an unexpected disconnect (SPEC §7): 0.5, 1, 2, 4 s,
    /// then every 8 s; give up after 2 minutes.
    private func scheduleReconnect() {
        let started = reconnectStarted ?? Date()
        reconnectStarted = started
        guard Date().timeIntervalSince(started) < 120 else {
            isReconnecting = false
            reconnectStarted = nil
            reconnectAttempt = 0
            state = .failed("Lost the connection to \(server.host) and couldn't get it back.")
            return
        }
        isReconnecting = true
        let delays = [0.5, 1, 2, 4]
        let delay = reconnectAttempt < delays.count ? delays[reconnectAttempt] : 8
        reconnectAttempt += 1
        log.add("Reconnecting in \(delay) s (attempt \(reconnectAttempt))")
        reconnectTask?.cancel()
        reconnectTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self.reconnect()
        }
    }

    private func run(_ run: ConnectRuns.ID) async {
        guard runs.isCurrent(run) else { return }
        do {
            guard let endpointId = server.irohEndpointId else { throw HostError.notPaired }
            // The saved hub first; while it does not answer, the network's
            // other machines that may stand in (never a managed one).
            let candidates = HubFailover.candidates(primary: server, peers: peerStore.peers(of: server.id))
            let peers = candidates.compactMap(\.name)
            log.add("Connecting to \(server.host) over iroh (\(endpointId.prefix(8)))"
                + (peers.isEmpty ? "" : "; after \(HubFailover.probe.components.seconds) s also \(peers.joined(separator: ", "))"))
            if !IrohLink.shared.isStarted { state = .connecting("Starting network…") }
            let (host, candidate) = try await HubFailover.first(of: candidates) { candidate in
                try await IrohLink.shared.connect(endpointId: candidate.endpointId, relayURL: candidate.relayURL)
            } discard: { await $0.close() }
            // Left, or connecting again, meanwhile: iroh doesn't stop a
            // connect when its task is cancelled.
            guard runs.isCurrent(run) else { return await host.close() }
            if let peer = candidate.name { log.add("\(server.host) did not answer: connected to \(peer) instead") }
            watchPath(host)
            connection = host
            hubEndpoint = candidate
            try await startManymux(host, run: run)
        } catch {
            guard runs.isCurrent(run) else { return log.add("An old connect attempt ended: \(error)") }
            fail(error)
        }
    }

    /// Closes the connection on purpose (app in background, user left).
    /// `seen`: the session on the screen was in front of the owner, not
    /// only connected for a push's answer or a refresh.
    func disconnect(seen: Bool = true) {
        intentionalDisconnect = true
        ringIsOld = true
        if seen { markOpened(currentWindowID) }
        reconnectTask?.cancel()
        isReconnecting = false
        reconnectStarted = nil
        reconnectAttempt = 0
        closeConnection()
        if !isDisconnected { state = .disconnected }
        log.add("Disconnected")
    }

    private func closeConnection() {
        runs.stop()
        let heartbeat = heartbeatTask
        heartbeatTask?.cancel()
        heartbeatTask = nil
        pathTask?.cancel()
        pathLabel = nil
        hubEndpoint = nil
        standIn = nil
        for task in tasks { task.cancel() }
        tasks.removeAll()
        mmRefreshTask?.cancel()
        let connection = connection
        let attachments = mmAttachedPages.compactMap { releaseMm($0) }
        let events = Array(mmEventFeeds.values)
        let members = Array(mmHosts.values)
        mmEventFeeds = [:]
        mmHosts = [:]
        mmHostNames = [:]
        mmHostErrors = [:]
        mmConnecting = []
        mmLastTry = [:]
        networkLoaded = nil
        self.connection = nil
        // iOS may suspend the app right after backgrounding: finish the
        // "no longer open" calls first, or pushes stay muted up to 60 s.
        let background = UIApplication.shared.beginBackgroundTask(withName: "disconnect")
        Task {
            defer { if background != .invalid { UIApplication.shared.endBackgroundTask(background) } }
            await heartbeat?.value
            if let connection {
                // No longer open: pushes resume right away.
                let hosts = members + [connection].filter { hub in !members.contains { $0 === hub } }
                await withTaskGroup(of: Void.self) { group in
                    for host in hosts {
                        group.addTask { await host.markClosed() }
                    }
                }
            }
            // Leave the session running for its other clients.
            for attachment in attachments { await attachment.detach() }
            for feed in events { await feed.close() }
            for host in members { await host.close() }
            await connection?.close()
        }
    }

    /// Polls the iroh path ("direct" / "relay") for the header.
    private func watchPath(_ host: IrohHost) {
        pathTask?.cancel()
        pathTask = Task {
            while !Task.isCancelled {
                let label = host.pathLabel
                if label != self.pathLabel {
                    if let label { self.log.add("iroh path: \(label)") }
                    self.pathLabel = label
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func fail(_ error: Error) {
        log.add("Error: \(error)")
        if isReconnecting, !intentionalDisconnect, Self.isTransient(error) {
            state = .disconnected
            scheduleReconnect()
            return
        }
        isReconnecting = false
        state = .failed(Self.describe(error, server: server))
    }

    /// Network trouble worth retrying, as opposed to not being paired.
    static func isTransient(_ error: Error) -> Bool {
        if case HostError.notPaired = error { return false }
        return true
    }

    static func describe(_ error: Error, server: ServerConfig) -> String {
        switch error {
        case HostError.notPaired:
            "This iPhone is not paired with \(server.host), or it was removed. Run `etd pair` on \(server.host)."
        case HostError.unreachable(let detail):
            "Can't reach \(server.host).\n\n(\(detail))"
        case HostError.closed(let detail), HostError.other(let detail):
            detail
        default:
            "\(error)"
        }
    }

    // MARK: - Pages

    /// Connects a new page's terminal to the controller.
    private func wire(_ page: WindowPage) {
        page.terminal.onInput = { [weak self, weak page] bytes in
            guard let self, let page else { return }
            self.send(bytes, to: page)
        }
        page.terminal.onSizeChange = { [weak self, weak page] cols, rows in
            guard let self, let page else { return }
            self.terminalResized(page, cols: cols, rows: rows)
        }
        page.terminal.onSwipe = { [weak self] next in self?.switchWindow(next: next) }
        page.terminal.onTap = { [weak self] in self?.keyWheelOpen = false }
        page.terminal.onBell = { [weak self, weak page] in
            guard let self, let page else { return }
            self.bellRang(in: page)
        }
        page.terminal.onDictationPrompt = { [weak page] text in
            page?.dictationPrompt = text != nil
        }
        page.terminal.onEditDictation = { [weak self, weak page] text in
            guard let self, let page else { return }
            self.composeRequest = ComposeRequest(page: page, text: text, dictated: true)
        }
    }

    // MARK: - Events

    /// A command finished or Claude wants input (both ring the bell; see
    /// nixos-config et-notify). In the app: vibrate and show a banner.
    private func bellRang(in page: WindowPage) {
        guard state == .connected else { return }
        if !isOnScreen(page) {
            callNext(page)
            page.hasBell = true
        }
        // In a session, another agent that asks gets the "Next" bar, which
        // stays; the toast is for the rest. The Logbook hears of the
        // question about two seconds after the bell.
        guard currentWindow != nil, page.id != currentWindowID, let link = page.mm,
              feed.row(machine: link.machine, name: link.name)?.isAgent == true else { return showBell(page) }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            await newsInSession()
            guard state == .connected else { return }
            if row(for: page)?.group == .asks {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            } else if page.id != currentWindowID {
                showBell(page)
            }
        }
    }

    private func showBell(_ page: WindowPage) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        bellBanner = page
        let shown = page
        Task {
            try? await Task.sleep(for: .seconds(4))
            if self.bellBanner === shown { self.bellBanner = nil }
        }
    }

    func dismissBellBanner() { bellBanner = nil }

    // MARK: - Read view (docs/PLAN-focus.md §3.3)

    /// The ⏎ key: on the page it sends the message.
    func enter(on page: WindowPage) {
        if isReading(page), let key = page.transcript { SessionPage(desk: self, page: page).enter(key) } else { send([0x0D], to: page) }
    }

    // MARK: - Questions (docs/PLAN-focus.md §3.2, §3.4)

    func row(for page: WindowPage) -> AgentFeed.Row? {
        page.mm.flatMap { feed.row(machine: $0.machine, name: $0.name) }
    }

    /// The next agent in the ring that waits for the owner, not the one on
    /// the screen: the "Next" bar.
    var nextAsking: (page: WindowPage, row: AgentFeed.Row)? {
        let ring = ring
        guard let here = ring.firstIndex(where: { $0.id == currentWindowID }) else { return nil }
        for page in ring[(here + 1)...] + ring[..<here] {
            if let row = row(for: page), row.group == .asks { return (page, row) }
        }
        return nil
    }

    /// The Logbook's and the Board's news.
    func news() async {
        await feed.refresh()
        rerank()
    }

    /// The news while a session is open: an agent that began to ask goes one
    /// swipe left; the others keep their place.
    func newsInSession() async {
        let before = Set(feed.rows(in: .asks).map(\.id))
        await news()
        guard currentWindow != nil else { return }
        for row in feed.rows(in: .asks) where !before.contains(row.id) {
            if let page = mmPages[row.id], windows.contains(where: { $0 === page }) { callNext(page) }
        }
    }

    /// The answer on a push. `wait`: how long its machine may take to connect.
    func answer(machine: String, name: String, askID: String, text: String, wait: Double) async -> AnswerResult {
        let started = Date()
        while state != .connected || (try? direct(machine)) == nil, Date().timeIntervalSince(started) < wait {
            try? await Task.sleep(for: .milliseconds(300))
        }
        return await answer(machine: machine, name: name, askID: askID, text: text)
    }

    /// A tap on the bell's toast. From Home it opens like a tap on its row;
    /// in a session it is the next page already.
    func openBell(_ page: WindowPage) {
        dismissBellBanner()
        if currentWindow == nil, let link = page.mm {
            openMm(machine: link.machine, name: link.name)
        } else {
            currentWindowID = page.id
        }
    }

    /// Opens the window a tapped notification named, once it exists.
    func openPendingWindow() {
        guard let target = Push.shared.pendingManymux else { return }
        // startManymux calls this again once connected.
        guard state == .connected, hubName != nil else { return }
        Push.shared.pendingManymux = nil
        openMm(machine: mmMachineName(for: target.machine), name: target.session)
    }

    /// Writes this phone's push token to ~/.config/et/devices on the server,
    /// where et-notify reads it, with the Live Activity push-to-start token
    /// when there is one (PLAN-board §6.1), and this device's iroh endpoint
    /// id: a file for it (etd 0.0.53, `NotifyFile`) is pushed to the record
    /// that has it. Runs after each attach, and when the Live Activity token
    /// changes (`activityTokenChanged`).
    private func registerPushToken() async {
        guard let connection, let token = Push.shared.token else { return }
        // The record, and its Live Activity token, only on the saved hub
        // (plans/005): a peer that stands in gets none.
        guard hubEndpoint?.isPeer == false else { return log.add("Push token not written: \(standIn ?? "via a peer")") }
        let id = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
        let activityToken = LiveActivities.shared.token
        // JSON, then one shell word: a quote or backslash in the name stays text (plans/007).
        let json = DeviceRecord.json(token: token, environment: Push.environment, bundle: "xyz.ericsharma.et",
                                     server: server.id.uuidString, name: UIDevice.current.name, activityToken: activityToken,
                                     endpointId: try? await IrohLink.shared.endpointId())
        let command = DeviceRecord.command(id: id, json: json)
        do {
            let result = try await connection.run(command)
            if result.exitCode == 0 { registeredActivityToken = activityToken }
            log.add(result.exitCode == 0 ? "Push token registered on \(server.host)\(activityToken == nil ? "" : " (with Live Activities)")"
                : "Push token not saved: \(result.output)")
        } catch {
            log.add("Push token not saved: \(error)")
        }
    }

    /// The Live Activity token in the device file at the last write.
    @ObservationIgnored private var registeredActivityToken: String?

    /// The Live Activity token arrived or changed, or Live Activities were
    /// turned on or off: write the device file again (the last attach wins).
    func activityTokenChanged() {
        guard state == .connected, hubEndpoint?.isPeer == false, LiveActivities.shared.token != registeredActivityToken else { return }
        Task { await registerPushToken() }
    }

    private func clearBadges() {
        guard let page = currentWindow else { return }
        page.hasBell = false
    }

    /// ⌘1…⌘9: the session at that place in Home's list, as the list is now.
    func openListed(_ place: Int) {
        let rows = feed.listed(by: UserDefaults.standard.bool(forKey: HomeView.byMachineKey) ? machines : nil)
        guard rows.indices.contains(place) else { return }
        openMm(machine: rows[place].machine, name: rows[place].name)
    }

    /// It is the session on the screen.
    func isOpen(_ row: AgentFeed.Row) -> Bool {
        currentWindow?.mm.map { $0.machine == row.machine && $0.name == row.name } ?? false
    }

    /// The pages the swipe goes through: the visible one and all that are not
    /// quiet.
    var ring: [WindowPage] {
        windows.filter { $0.id == currentWindowID || !quietPages.contains($0.id) }
    }

    /// Two-finger swipe: the next or previous session in the ring.
    func switchWindow(next: Bool) {
        let ring = ring
        guard let i = ring.firstIndex(where: { $0.id == currentWindowID }), ring.count > 1 else { return }
        currentWindowID = ring[(i + (next ? 1 : -1) + ring.count) % ring.count].id
    }

    /// Ranks the sessions again (the feed has news); on Home the pages
    /// follow.
    func rerank() { syncPages() }

    /// What a page is called everywhere: the nickname, else what its agent
    /// works on.
    func title(for page: WindowPage) -> String {
        if let nickname = page.mmNickname { return nickname }
        if let link = page.mm, let row = feed.row(machine: link.machine, name: link.name) { return row.title }
        return page.title.isEmpty ? page.name : page.title
    }

    /// "etd on trigkey".
    func place(of page: WindowPage) -> String {
        guard let link = page.mm else { return "" }
        let place = feed.row(machine: link.machine, name: link.name)?.place ?? Nicknames.shared.machine(link.machine)
        return page.isManaged ? place + " · managed, no terminal" : place
    }

    private func markOpened(_ id: WindowID?) {
        guard let link = windows.first(where: { $0.id == id })?.mm else { return }
        feed.markOpened(machine: link.machine, name: link.name)
    }

    /// `page` rang while another session is on the screen: one swipe to it.
    private func callNext(_ page: WindowPage) {
        guard let current = currentWindow, current !== page else { return }
        quietPages.remove(page.id)
        let byID = Dictionary(windows.map { ($0.id.description, $0) }, uniquingKeysWith: { a, _ in a })
        let waiting = Set(windows.filter { ($0.hasBell || row(for: $0)?.group == .asks) && $0 !== page }.map(\.id.description))
        let order = AgentRank.callNext(page.id.description, in: windows.map(\.id.description), current: current.id.description, waiting: waiting)
        let pages = order.compactMap { byID[$0] }
        if pages.map(\.id) != windows.map(\.id) { windows = pages }
    }

    // MARK: - Image upload

    /// Copilot mode (✨): the current window's transcript replaces its
    /// terminal (CopilotView).
    var copilotMode = false
    /// Copilot's per-window state: the transcript as loaded and the steps
    /// ticked. Kept across window switches, so steps from several windows
    /// (machines) can go to the model together.
    struct CopilotWindow {
        var host: String
        var turns: [Transcript.Turn]
        var selected: Set<String>
        /// The conversation and branch the turns are of (`copilotSource`).
        var source: String
        var picked: [Transcript.Turn] { turns.filter { selected.contains($0.id) } }
    }
    var copilotWindows: [WindowID: CopilotWindow] = [:]

    /// What a window's Copilot turns must be of: its transcript, and the
    /// branch Pi is at. Turns of another one are not shown or sent.
    func copilotSource(for page: WindowPage) -> String {
        guard let key = page.transcript else { return page.id.description }
        return key.id + "#" + (logbook.branch(key) ?? "")
    }

    /// The window's Copilot turns, if they are of what it shows now.
    func copilotWindow(for page: WindowPage) -> CopilotWindow? {
        copilotWindows[page.id].flatMap { $0.source == copilotSource(for: page) ? $0 : nil }
    }

    /// Dictated with the mic while Copilot is open; CopilotView adds it to
    /// its instruction box and clears it.
    var copilotDictation: String?

    /// Shown while an upload runs or after it finishes.
    private(set) var uploadStatus: String?
    /// Sends of files from this device that run now, with progress and
    /// Cancel (plans/006).
    private(set) var sends: [PhoneSend] = []
    /// The share extension's outbox as last read, for Files.
    private(set) var outbox: [OutboxEntry] = []
    /// Why the outbox can't be read now; nil when it can.
    private(set) var outboxError: String?
    /// Why each outbox job that failed this run failed. It is not tried
    /// again by itself until the next launch; Files has Retry.
    private(set) var shareFailures: [String: String] = [:]
    /// Outbox jobs being sent now.
    private(set) var shareJobsSending: Set<String> = []
    /// What the share extension has now.
    @ObservationIgnored fileprivate var sharedAgents: [ShareStore.Agent]?

    /// A photo from the key row: pasted into the session (Claude sees an
    /// image).
    func uploadImage(_ data: Data, fileExtension: String, to page: WindowPage) {
        pasteMm(data, ext: fileExtension, to: page)
    }

    /// Files to ~/etd-downloads on the window's machine (PLAN-files F6),
    /// any type and size; the paths are typed into the window (quoted, a
    /// space, no Enter) unless etd typed them. `staged`: our own copies,
    /// deleted after.
    func sendFiles(_ urls: [URL], to page: WindowPage, staged: Bool) {
        guard !urls.isEmpty else { return }
        guard !page.isManaged else { return flash("A managed Pi has no prompt to type the paths at. Nothing was sent.") }
        guard let mm = page.mm else { return flashUpload("Couldn't send: not connected") }
        let label = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
        // The machine reads the files during the send.
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        startSend(urls, label: label, to: mm.machine, session: mm.name) { [self] result in
            for url in scoped { url.stopAccessingSecurityScopedResource() }
            if staged { for url in urls { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
            switch result {
            case .success(let sent)?:
                if !sent.typed, !sent.paths.isEmpty {
                    send(Array((sent.paths.map(Self.shellQuoted).joined(separator: " ") + " ").utf8), to: page)
                }
                flashUpload("\(label) sent" + (isReading(page) ? Self.withNext : "; its path is at the prompt of \(title(for: page))"))
            case .failure(let error)?:
                flashUpload("Couldn't send: \(Self.describeMm(error))")
            case nil:
                break
            }
        }
    }

    /// Sends `urls` to ~/etd-downloads on `machine` (etd types the paths
    /// into `session`), shown in `sends`. The send has a connection of its
    /// own: Cancel closes it, and the machine stops reading (et-link has no
    /// cancel of its own). `done` runs once, with nil when cancelled.
    private func startSend(_ urls: [URL], label: String, to machine: String, session: String?,
                           done: @escaping @MainActor (Result<SentFiles, any Error>?) -> Void) {
        let send = PhoneSend(label: label, machine: machine)
        sends.append(send)
        log.add("Sending \(label) to \(machine)\(session.map { "/" + $0 } ?? "")")
        let paths = urls.map(\.path)
        send.task = Task {
            let result: Result<SentFiles, any Error>
            do {
                let host = try await sendHost(machine, for: send)
                let sent = try await host.sendFiles(paths, session: session) { done, total in
                    Task { @MainActor in send.progress(done: done, total: total) }
                }
                result = .success(sent)
            } catch {
                result = .failure(error)
            }
            await send.host?.close()
            sends.removeAll { $0 === send }
            guard !send.cancelled else { return done(nil) }
            switch result {
            case .success(let sent):
                log.add("Sent to \(machine): \(sent.paths.joined(separator: " "))\(sent.typed ? " (typed by etd)" : "")")
            case .failure(let error):
                log.add("Send of \(label) to \(machine) failed: \(error)")
            }
            done(result)
        }
    }

    /// A connection of the send's own to the machine's etd; the shared one
    /// when its endpoint is not known (then Cancel only stops waiting).
    private func sendHost(_ machine: String, for send: PhoneSend) async throws -> IrohHost {
        let endpoint: (id: String, relay: String?)
        if machine == hubName, let hub = hubEndpoint {
            endpoint = (hub.endpointId, hub.relayURL)
        } else if let member = networkMachines.first(where: { $0.name == machine }) {
            endpoint = (member.endpointId, member.relayUrls.first)
        } else {
            let (host, hop) = try route(machine)
            guard hop == nil else { throw Self.notInNetwork(machine) }
            return host
        }
        let host = try await IrohLink.shared.connect(endpointId: endpoint.id, relayURL: endpoint.relay)
        send.host = host
        send.path = host.pathLabel
        if send.cancelled { await host.close() }
        return host
    }

    /// Files go only to machines that run etd themselves, not to ones that
    /// the hub reaches by ssh.
    static func notInNetwork(_ machine: String) -> HostError {
        .other("\(machine) isn't in the etd network, so files can't go there. Run etd join on it first.")
    }

    /// Stops a send now: its connection closes, its files stay.
    func cancelSend(_ send: PhoneSend) {
        guard !send.cancelled else { return }
        send.cancelled = true
        sends.removeAll { $0 === send }
        log.add("Send of \(send.label) to \(send.machine) cancelled")
        if let host = send.host { Task { await host.close() } }
        flashUpload("Cancelled: \(send.label) was not sent")
    }

    /// What was sent waits at the terminal's prompt, which a page does not
    /// show.
    private static let withNext = ". It goes with your next message"

    private func flashUpload(_ text: String) {
        uploadStatus = text
        Task {
            try? await Task.sleep(for: .seconds(4))
            if uploadStatus == text { uploadStatus = nil }
        }
    }

    static func shellQuoted(_ path: String) -> String {
        path.allSatisfy { $0.isLetter || $0.isNumber || "/._-~".contains($0) } ? path : Shell.quote(path)
    }

    /// A copy of `data` in our temporary folder, for `sendFiles`.
    static func stage(_ data: Data, name: String) throws -> URL {
        let url = try stagingFolder().appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// A copy of a file in our temporary folder (same name), for `sendFiles`.
    static func stage(copyOf file: URL) throws -> URL {
        let url = try stagingFolder().appendingPathComponent(file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: url)
        return url
    }

    private static func stagingFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("et-send/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - "E.T. is open" signal for push notifications

    // et-notify (nixos-config) skips pushes while E.T. is open: etd's
    // `Foreground` for 60 s, renewed every 20 s, or on an older etd a
    // heartbeat file under a minute old. The app also connects with nobody
    // there, to answer a push from the Lock Screen: then it is not open, and
    // what another agent asks in that moment is still pushed.

    private static var onScreen: Bool { UIApplication.shared.applicationState != .background }

    /// "E.T. is open" for 60 s, while the app is on the screen.
    nonisolated private static func markOpen(_ host: IrohHost) async {
        guard !Task.isCancelled, await onScreen else { return }
        await host.markOpen()
    }

    // MARK: - Presets

    private var presetKey: String { "presets.\(server.id.uuidString)" }

    /// The chosen key set, else the profile of the agent that runs there
    /// (PLAN-multi-agent): its keys, paste, `@path` and prompts.
    func preset(for page: WindowPage) -> KeyPreset {
        if let link = page.mm, let chosen = presetChoices.preset(machine: link.machine, name: page.name) {
            return chosen
        }
        return agent(for: page).map(KeyPreset.init(profile:)) ?? .shell
    }

    /// The agent that runs in a window or session: from its program, else
    /// from etd (its process there, or its transcript), else from its
    /// command, name or title.
    func agent(for page: WindowPage) -> AgentProfile? {
        let verified = page.mm.flatMap { logbook.agent(machine: $0.machine, mmSession: page.name) } ?? page.transcript.flatMap(logbook.agent)
        return AgentProfile.matching(currentCommand: page.currentCommand, command: page.mm?.command ?? "",
                                     name: page.name, title: page.title, verified: verified)
    }

    /// etd records the transcript of `agent` (the one that runs there) on
    /// the page's machine, and this app reads it.
    func recordsTranscript(_ page: WindowPage, agent: AgentProfile?) -> Bool {
        guard let agent, let machine = page.mm?.machine else { return false }
        return logbook.records(agent.id, on: machine)
    }

    /// The agent's last reply when its page has all of the transcript, on
    /// the branch it is at now (Pi): never a sibling's.
    private func lastReply(_ page: WindowPage) -> String? {
        reader.lastReply(page.transcript, branch: page.transcript.flatMap(logbook.branch))
    }

    /// The agent Copilot and Speaker name: the one that runs there, else
    /// the key row's.
    func copilotAgent(for page: WindowPage) -> AgentProfile? {
        agent(for: page) ?? preset(for: page).profile
    }

    /// "Claude", "Grok"…, or "Agent" when no profile matches.
    func agentName(for page: WindowPage) -> String {
        copilotAgent(for: page)?.shortName ?? "Agent"
    }

    func setPreset(_ preset: KeyPreset, for page: WindowPage) {
        guard let link = page.mm else { return }
        presetChoices.choose(preset, machine: link.machine, name: page.name)
        savePresets()
    }

    /// A renamed session keeps its key row.
    private func presetRenamed(_ name: String, to new: String, on machine: String) {
        presetChoices.rename(machine: machine, from: name, to: new)
        savePresets()
    }

    private func savePresets() {
        UserDefaults.standard.set(presetChoices.chosen.mapValues(\.rawValue), forKey: presetKey)
    }

    // MARK: - Input and size

    /// Keys. With no attachment they go nowhere.
    func send(_ bytes: [UInt8], to page: WindowPage) { input(of: page)?.type(bytes) }

    /// nil: no attachment, or view only.
    private func input(of page: WindowPage) -> SessionInput? {
        // Anything typed after dictation means the dictated text is no
        // longer at the end of the input line, so Edit can't take it back.
        page.terminal.dismissDictationPrompt()
        guard let link = page.mm, !page.readOnly else { return nil }
        if link.watching {
            log.add("Input dropped: \(page.name) is only watched")
            return nil
        }
        if link.input == nil { log.add("Input dropped: \(page.name) not attached") }
        return link.input
    }

    /// E.T.'s mic finished: type the text into the window (no Enter), then
    /// offer Edit, same as after keyboard dictation.
    func sendDictated(_ text: String, to page: WindowPage) {
        page.terminal.dismissDictationPrompt()
        guard !text.isEmpty else { return }
        if isReading(page) { return reader.write(text, to: page) }
        // Typed, a line break would run the line before it: such text goes
        // as a paste, which Edit can't take back.
        if text.contains(where: \.isNewline) { return send(pasted(text, for: page), to: page) }
        // Text that went nowhere is not there for Edit to erase, and its
        // backspaces would erase what is.
        guard let input = input(of: page) else { return }
        input.type(Array(text.utf8))
        page.terminal.offerEdit(text)
    }

    /// The window's last "Next:" paragraph, for the speaker button: from
    /// the agent's last reply when its page has it, else from the
    /// terminal's copy. A miss logs the screen's tail.
    func nextStep(in page: WindowPage) async -> String? {
        if let reply = lastReply(page), let next = NextStep.extract(fromReply: reply) { return next }
        let text = page.terminal.frozenText().text
        if let next = NextStep.extract(from: text) { return next }
        let tail = text.split(separator: "\n", omittingEmptySubsequences: false).suffix(15)
        log.add("No Next: in \(page.name). Last lines:\n" + tail.joined(separator: "\n"))
        return nil
    }

    /// The agent's whole last reply in the window, summarized for
    /// listening: the exact text when its page has it, else the screen's.
    func summarizeLastReply(in page: WindowPage) async throws -> String {
        if let reply = lastReply(page) { return try await summarize(reply) }
        let text = page.terminal.frozenText().text
        guard let reply = ClaudeReply.extract(from: text) else { throw SummaryError.noReply(agentName(for: page)) }
        return try await summarize(reply)
    }

    /// Asks the summary model (SummarySettings) via curl on the hub.
    func summarize(_ text: String) async throws -> String {
        try await complete(system: SummarySettings.prompt, user: text, maxTokens: 200)
    }

    /// One chat completion on the summary model (SummarySettings), via curl
    /// on the hub: summaries and the Copilot.
    func complete(system: String, user text: String, maxTokens: Int) async throws -> String {
        guard let connection else { throw SummaryError.notConnected }
        let provider = SummarySettings.provider
        var body: [String: Any] = [
            "messages": [["role": "system", "content": system], ["role": "user", "content": text]],
            // Grok models may reason first, and that counts against the limit.
            "max_tokens": provider == .grok ? max(4000, maxTokens * 4) : maxTokens,
            "temperature": 0.3,
        ]
        // The Mac mini's llama-server / Qwen: answer directly, no thinking
        // pass. Another server may refuse a field it doesn't know.
        if provider == .local { body["chat_template_kwargs"] = ["enable_thinking": false] }
        if SummarySettings.isConfigured, !SummarySettings.model.isEmpty {
            body["model"] = SummarySettings.model
        } else if !SummarySettings.isConfigured {
            // Filled in on the server from <prefix>_MODEL; llama-server
            // takes an empty one.
            body["model"] = "__ET_MODEL__"
        }
        // A long request goes to a file first (Board #188).
        let payload = ScriptPayload(base64: try JSONSerialization.data(withJSONObject: body).base64EncodedString())
        do {
            for write in payload.writes {
                let (output, code) = try await connection.run(write)
                guard code == 0 else {
                    log.add("Summary request not written (exit \(code)): \(output.prefix(300))")
                    throw SummaryError.failed("Couldn't send the request to the server")
                }
                try Task.checkCancellation()
            }
        } catch {
            if let discard = payload.discard { _ = try? await connection.run(discard) }
            throw error
        }
        var script = payload.setup + "k=; m=; "
        if SummarySettings.isConfigured {
            // Set in the app.
            script += "u=\(Shell.quote(SummarySettings.url)); "
            if !SummarySettings.keyFile.isEmpty {
                script += "f=\(Shell.quotePath(SummarySettings.keyFile)); k=$(sed -n 's/^[A-Za-z_]*KEY=//p' \"$f\" | head -1); " +
                    "[ -n \"$k\" ] || k=$(cat \"$f\"); "
            }
        } else {
            // The server's own file (<prefix>_URL, _KEY or _KEY_CMD, _MODEL),
            // so the key never has to be typed on the phone. _KEY_CMD prints
            // a fresh token (Grok: Hermes's xAI sign-in).
            let p = provider.envPrefix
            script += "u=; c=; for f in \"${XDG_CONFIG_HOME:-$HOME/.config}/et/summary.env\" /run/secrets/rendered/et-summary.env; do " +
                "[ -r \"$f\" ] || continue; u=$(sed -n 's/^\(p)_URL=//p' \"$f\" | head -1); " +
                "k=$(sed -n 's/^\(p)_KEY=//p' \"$f\" | head -1); c=$(sed -n 's/^\(p)_KEY_CMD=//p' \"$f\" | head -1); " +
                "m=$(sed -n 's/^\(p)_MODEL=//p' \"$f\" | head -1); break; done; " +
                "[ -n \"$u\" ] || { echo ET_NO_SUMMARY_CONFIG; exit 3; }; " +
                "if [ -n \"$c\" ]; then k=$(\"$c\" 2>/dev/null | tail -n 1); " +
                "[ -n \"$k\" ] || { echo ET_KEY_CMD_FAILED; \"$c\" 2>&1 | tail -n 3; exit 4; }; fi; "
        }
        // Model names are plain [A-Za-z0-9._-], safe inside sed.
        script += Shell.bearerFile +
            "\(payload.feed) | " +
            "sed \"s/__ET_MODEL__/$m/\" | " +
            "curl -sS -m 120 -H 'Content-Type: application/json' -H \"@$h\" -d @- \"$u\"; c=$?; rm -f \"$h\"; exit $c"
        let started = Date()
        let (output, code) = try await connection.run(script)
        try Task.checkCancellation()
        if code == 3, output.contains("ET_NO_SUMMARY_CONFIG") { throw SummaryError.notConfigured }
        if code == 4, output.hasPrefix("ET_KEY_CMD_FAILED") {
            log.add("Summary key command failed: \(output.suffix(300))")
            throw SummaryError.failed(provider == .grok
                ? "Grok sign-in failed: run hermes auth add xai-oauth on the server"
                : "The summary key command failed")
        }
        guard code == 0, let data = output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            log.add("Summary failed (exit \(code)): \(output.prefix(300))")
            throw SummaryError.failed(code == 0 ? "Unexpected answer from the summary model" : "Summary model unreachable: \(output.prefix(120))")
        }
        // OpenAI style: {"error": {"message": …}}; xAI: {"error": "…"}.
        if let error = json["error"] as? [String: Any] {
            throw SummaryError.failed("Summary model: \(error["message"] as? String ?? "error")")
        }
        if let error = json["error"] as? String {
            throw SummaryError.failed("Summary model: \(error)")
        }
        guard let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              var summary = message["content"] as? String else {
            throw SummaryError.failed("Unexpected answer from the summary model")
        }
        // Some models still emit a thinking block.
        if let end = summary.range(of: "</think>") { summary = String(summary[end.upperBound...]) }
        summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        log.add("Summary in \(String(format: "%.1f", Date().timeIntervalSince(started))) s (\(text.count) chars in)")
        guard !summary.isEmpty else { throw SummaryError.failed("The summary model returned nothing") }
        return summary
    }

    /// The page's transcript, the one the Logbook names for the session:
    /// from the archive, for every agent it records; else, for Claude, from
    /// the file on the machine it runs on. Without one, an error, never
    /// another session's.
    func transcript(for page: WindowPage) async throws -> (host: String, turns: [Transcript.Turn]) {
        guard let link = page.mm else { throw SummaryError.notConnected }
        // Opened before the Logbook answered: ask it once.
        if page.transcript == nil { await news() }
        guard let key = page.transcript else {
            throw SummaryError.failed("The Logbook has no transcript for this session (or it is set to Do not record)")
        }
        do {
            return (link.machine, try await logbookTurns(key))
        } catch {
            guard agent(for: page)?.id == "claude" else { throw error }
            log.add("Transcript \(key.id): \(error.localizedDescription); reading the file on \(link.machine)")
        }
        guard let script = Transcript.fetchScript(sessionId: key.sessionId) else {
            throw SummaryError.failed("Unexpected session id from the Logbook: \(key.sessionId.prefix(40))")
        }
        let host = link.machine
        let started = Date()
        // On the session's own machine (ExecOn for machines other than the hub).
        let (output, code) = try await run(script, on: link.machine)
        if code == 3, output.contains("ET_NO_TRANSCRIPT") { throw SummaryError.failed("This session's transcript isn't on \(host)") }
        guard code == 0, let fetched = Transcript.decodeFetchOutput(output) else {
            log.add("Transcript fetch failed on \(host) (exit \(code)): \(output.prefix(300))")
            throw SummaryError.failed("Couldn't read Claude's transcript on \(host)")
        }
        let turns = Transcript.parse(lines: fetched.lines)
        log.add("Transcript \(fetched.path) on \(host): \(turns.count) turns in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
        return (host, turns)
    }

    /// A transcript's turns as the archive has them now: its last 3 MB, or
    /// more when those have no prompt. Of Pi's, the branch it is at.
    private func logbookTurns(_ key: LogbookKey) async throws -> [Transcript.Turn] {
        guard archiveHost() != nil else { throw SummaryError.failed("No archive machine connected") }
        let transcript = LogbookTranscript(key: key, agent: feed.transcriptAgent(key), readers: EtLinkTurns.reader,
                                           archive: { [weak self] in self?.archiveHost() }, log: { [weak self] in self?.log.add($0) })
        defer { transcript.stop() }
        transcript.select(leaf: logbook.branch(key))
        transcript.start(size: feed.transcriptBytes(key))
        let deadline = Date.now.addingTimeInterval(30)
        while !transcript.complete || !transcript.onBranch, transcript.error == nil {
            guard Date.now < deadline else { throw SummaryError.failed("The Logbook took too long to send the transcript") }
            try await Task.sleep(for: .milliseconds(100))
        }
        if let error = transcript.error { throw SummaryError.failed("Logbook: \(error)") }
        // The replies before the first prompt of the loaded part.
        return transcript.turns.filter { $0.id != Transcript.leadingTurnID }
    }

    /// Reads `text` aloud: the server's natural voice if there is one
    /// (VoiceSettings), else the phone's own.
    func say(_ text: String) async {
        if VoiceSettings.natural, let audio = try? await speech(for: text) {
            guard !Task.isCancelled else { return }
            if Speaker.shared.play(audio) { return }
        }
        guard !Task.isCancelled else { return }
        Speaker.shared.speak(text)
    }

    /// mp3 from the speech model at ET_TTS_URL in the hub's summary.env
    /// (ET_TTS_MODEL, else Kokoro), via curl there; nil if none is set up.
    func speech(for text: String) async throws -> Data? {
        guard let connection else { throw SummaryError.notConnected }
        let body: [String: Any] = [
            "model": "__ET_TTS_MODEL__", "input": text,
            "voice": VoiceSettings.voice, "response_format": "mp3",
        ]
        let payload = try JSONSerialization.data(withJSONObject: body).base64EncodedString()
        let script = "u=; k=; m=; for f in \"${XDG_CONFIG_HOME:-$HOME/.config}/et/summary.env\" /run/secrets/rendered/et-summary.env; do " +
            "[ -r \"$f\" ] || continue; u=$(sed -n 's/^ET_TTS_URL=//p' \"$f\" | head -1); " +
            "k=$(sed -n 's/^ET_TTS_KEY=//p' \"$f\" | head -1); [ -n \"$k\" ] || k=$(sed -n 's/^ET_SUMMARY_KEY=//p' \"$f\" | head -1); " +
            "m=$(sed -n 's/^ET_TTS_MODEL=//p' \"$f\" | head -1); " +
            "[ -n \"$u\" ] && break; done; " +
            "[ -n \"$u\" ] || { echo ET_NO_TTS_CONFIG; exit 3; }; " +
            "[ -n \"$m\" ] || m=mlx-community/Kokoro-82M-bf16; " +
            Shell.bearerFile + "t=$(mktemp) || exit 4; " +
            // Model names are plain [A-Za-z0-9._/-], safe inside sed.
            "printf %s \(Shell.quote(payload)) | base64 -d | sed \"s|__ET_TTS_MODEL__|$m|\" | " +
            "curl -sSf -m 60 -H 'Content-Type: application/json' -H \"@$h\" -d @- -o \"$t\" \"$u\" " +
            "&& base64 < \"$t\"; c=$?; rm -f \"$t\" \"$h\"; exit $c"
        let started = Date()
        let (output, code) = try await connection.run(script)
        try Task.checkCancellation()
        if code == 3, output.contains("ET_NO_TTS_CONFIG") { return nil }
        guard code == 0, let audio = Data(base64Encoded: output, options: .ignoreUnknownCharacters), audio.count > 1000 else {
            log.add("Speech failed (exit \(code)): \(output.prefix(300))")
            throw SummaryError.failed("Voice model unreachable")
        }
        log.add("Speech in \(String(format: "%.1f", Date().timeIntervalSince(started))) s (\(audio.count / 1024) KB)")
        return audio
    }

    /// Window names and the last ~400 lines of each window, for dictation
    /// names (Vocabulary).
    func refreshVocabularyFromScreens() {
        let screens = windows.map { page in
            page.terminal.frozenText().text.split(separator: "\n", omittingEmptySubsequences: false)
                .suffix(400).joined(separator: "\n")
        }
        Vocabulary.shared.refreshFromScreens(windowNames: windows.map(\.name) + [server.host], screens: screens)
    }

    /// Finds git repos and their files for dictation (Vocabulary).
    func discoverVocabulary() async {
        await discoverMmVocabulary()
    }

    /// Pastes clipboard text into the window. When the program asked for
    /// bracketed paste (shells, Claude Code), the text is marked as a paste,
    /// so a multi-line paste arrives as one block instead of running line by
    /// line. Paste markers in the text are removed (Board #170).
    func paste(_ text: String, to page: WindowPage) {
        guard !text.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if isReading(page) { return reader.write(text, to: page) }
        send(pasted(text, for: page), to: page)
    }

    /// `text` as a paste: marked as one, or with each line ended by Enter.
    private func pasted(_ text: String, for page: WindowPage) -> [UInt8] {
        page.terminal.terminal.bracketedPasteMode
            ? BracketedPaste.wrap(text) : Array(text.replacingOccurrences(of: "\n", with: "\r").utf8)
    }

    /// Sends compose-bar text (SPEC §6.2). Multi-line text goes to agent
    /// windows as a bracketed paste (the profile's `multiline`), so the agent
    /// gets one message instead of one per line; in shells each line runs.
    /// Returns when the terminal has it, or why it has not.
    func sendComposed(_ text: String, to page: WindowPage, pressEnter: Bool) async -> SendResult {
        var bytes: [UInt8]
        if text.contains("\n") && preset(for: page).profile?.multiline == "bracketed-paste" {
            bytes = BracketedPaste.wrap(text)
        } else {
            bytes = Array(text.replacingOccurrences(of: "\n", with: "\r").utf8)
        }
        if pressEnter { bytes.append(0x0D) }
        return await deliver(bytes, to: page)
    }

    /// Types a message that the session can have already: without Enter, also
    /// between its lines, so the owner looks first.
    func typeAgain(_ text: String, to page: WindowPage) async -> SendResult {
        guard text.contains("\n") else { return await deliver(Array(text.utf8), to: page) }
        guard page.terminal.terminal.bracketedPasteMode else {
            flash("This program would run each line. Copy the text instead.")
            return .unsure
        }
        return await deliver(BracketedPaste.wrap(text), to: page)
    }

    /// False: this program would run each line of it (`typeAgain`).
    func canSendAgain(_ message: MessageField.Unsent, to page: WindowPage) -> Bool {
        !message.unsure || !message.text.contains("\n") || page.terminal.terminal.bracketedPasteMode
    }

    /// Sends the text of a compose box, or (`again`) the message of it that
    /// did not get there. `sent`: the session has it, and with Enter or not.
    func send(_ box: ComposeBox, to page: WindowPage, again: Bool = false, sent: @escaping (_ message: String, _ entered: Bool) -> Void) {
        let unsure = again && box.field.unsent?.unsure == true
        guard let message = again ? box.field.beginAgain()?.text : box.field.begin() else { return }
        let enter = box.pressEnter && !unsure
        Task {
            let result = unsure ? await typeAgain(message, to: page) : await sendComposed(message, to: page, pressEnter: enter)
            box.field.end(result)
            if result == .sent { return sent(message, enter) }
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            // Closed meanwhile: the page's own field has it from now on.
            if !box.isOpen, let unsent = box.field.unsent { reader.lose(unsent, of: page, title: page.displayName) }
        }
    }

    private func deliver(_ message: [UInt8], to page: WindowPage) async -> SendResult {
        guard let input = input(of: page) else { return .notSent }
        let result = await input.send(message)
        if result != .sent { log.add("A message to \(page.name) did not get there: \(result)") }
        return result
    }

    /// Debounced 150 ms (SPEC §2.5). The pinned session's terminal has its
    /// own size; all the others lie in one place, at one size.
    private func terminalResized(_ page: WindowPage, cols: Int, rows: Int) {
        guard cols > 1, rows > 1 else { return }
        if page.id == pinnedWindowID {
            pinnedSize = (cols, rows)
            pinnedResizeTask?.cancel()
            pinnedResizeTask = Task {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                mmResized(page)
            }
            return
        }
        terminalSize = (cols, rows)
        resizeTask?.cancel()
        resizeTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            mmResized()
        }
    }
}

// MARK: - manymux (PLAN-manymux §3, §4 B3)

extension SessionController {
    /// Where a machine's calls go: the hub and network machines answer for
    /// themselves (`machine: nil`); machines reached by ssh from the hub
    /// go through the hub by name (until they join the network, N6).
    private func route(_ machine: String) throws -> (host: IrohHost, machine: String?) {
        guard let hub = connection else { throw SummaryError.notConnected }
        if machine == hubName { return (hub, nil) }
        guard networkMachines.contains(where: { $0.name == machine }) else { return (hub, machine) }
        guard let host = mmHosts[machine] else {
            throw HostError.unreachable(mmConnecting.contains(machine) ? "Connecting…" : "Not reachable: \(mmHostErrors[machine] ?? "not connected")")
        }
        return (host, nil)
    }

    /// This device's path to a machine: "direct", "relay", or nil without
    /// a connection (plans/007).
    func path(of machine: String) -> String? {
        machine == hubName ? pathLabel : mmHosts[machine]?.pathLabel
    }

    func direct(_ machine: String) throws -> IrohHost {

        let (host, hop) = try route(mmMachineName(for: machine))
        guard hop == nil else { throw HostError.other("\(machine) is not in the etd network") }
        return host
    }

    /// Every machine with its own connection (hub and network machines),
    /// by name: the Files screen asks each.
    func directHosts() -> [String: IrohHost] {
        var hosts = mmHosts
        if let hub = connection, let hubName { hosts[hubName] = hub }
        return hosts
    }

    /// The network's machines without a connection yet (connecting, or not
    /// reachable), with why: the Browser waits for them.
    func unconnectedMachines() -> [String: String] {
        var out: [String: String] = [:]
        for machine in networkMachines where mmHosts[machine.name] == nil {
            out[machine.name] = mmConnecting.contains(machine.name) ? "connecting…" : (mmHostErrors[machine.name] ?? "not connected")
        }
        return out
    }

    /// The Logbook's archive machine (PLAN-logbook D6): the network's first
    /// archive if it is connected, else the hub.
    func archiveHost() -> IrohHost? {
        let hosts = directHosts()
        return network?.archive.lazy.compactMap { hosts[$0] }.first ?? connection
    }

    /// The network's machines other than the hub, by name. While a peer
    /// stands in, the saved hub is one of them (it may wake).
    private var networkMachines: [NetMember] {
        let hub = hubEndpoint?.endpointId ?? server.irohEndpointId
        return (network?.members ?? [])
            .filter { $0.isMachine && $0.endpointId != hub }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A machine name from a push or an event (a network name, or a node's
    /// host name for itself) → the name in `machines`.
    func mmMachineName(for name: String) -> String {
        // A member name first: another machine may be named like the hub's host name.
        if mmHostNames[name] != nil || name == hubName || networkMachines.contains(where: { $0.name == name }) { return name }
        if name == hubHostName, let hubName { return hubName }
        return mmHostNames.first { $0.value == name }?.key ?? name
    }

    /// Machines answer in well under a second; one that is asleep never does.
    /// The session on the screen (or the one a notification opens) needs its
    /// machine, or `attachMm` goes back to Home.
    private func waitForMachines() async {
        var needed: Set<String> = []
        if let machine = currentWindow?.mm?.machine { needed.insert(machine) }
        if let target = Push.shared.pendingManymux { needed.insert(mmMachineName(for: target.machine)) }
        let started = Date()
        while !Task.isCancelled,
              StartWait.keepWaiting(waited: Date().timeIntervalSince(started), connecting: mmConnecting, needed: needed) {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Home opens in the right order: up to a second for the first news of
    /// the agents. A session that is on the screen (still, or from a push)
    /// does not wait; the pages around it are ranked when the news is there.
    private func firstRank() async {
        let news = Task {
            await feed.refresh()
            rerank()
            guard ringIsOld else { return }
            ringIsOld = false
            if let current = currentWindow { rankRing(from: current) }
        }
        guard currentWindow == nil, Push.shared.pendingManymux == nil else { return }
        let started = Date()
        while !feed.loaded, !news.isCancelled, Date().timeIntervalSince(started) < 1 {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func startManymux(_ host: IrohHost, run: ConnectRuns.ID) async throws {
        state = .connecting("Loading machines…")
        let hostName = try await host.hostName()
        guard runs.isCurrent(run) else { return }
        hubHostName = hostName
        await loadNetwork(host)
        guard runs.isCurrent(run) else { return }
        hubName = network?.members.first { $0.endpointId == hubEndpoint?.endpointId }?.name ?? hostName
        if hubEndpoint?.isPeer == true, let hubName {
            let saved = network?.members.first { $0.endpointId == server.irohEndpointId }?.name ?? server.host
            standIn = HubFailover.banner(peer: hubName, hub: saved)
            flash(standIn ?? "")
        }
        // Give the network machines a moment, so the first list has them; a
        // late one joins it when it connects (scheduleMmRefresh).
        connectNetworkMachines()
        await waitForMachines()
        guard runs.isCurrent(run) else { return }
        await refreshMachines()
        guard runs.isCurrent(run) else { return }
        await firstRank()
        guard runs.isCurrent(run) else { return }
        state = .connected
        isReconnecting = false
        reconnectStarted = nil
        reconnectAttempt = 0
        log.add("Ready: manymux on \(machines.map { "\($0.name) (\($0.connecting ? "connecting" : $0.error == nil ? "\($0.sessions.count)" : "error"))" }.joined(separator: ", "))")
        tasks.append(Task { [weak self] in
            let error = await host.waitClosed()
            self?.mmConnectionEnded(host, error: error)
        })
        startMmEvents(host, machine: hubName ?? hostName, hub: host)
        // Each machine's events refresh its list; a full list every 30 s in
        // case an event was missed. (Every `mm` call is an `mm agent` start.)
        tasks.append(Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, self.connection === host else { return }
                await self.refreshMachines()
            }
        })
        startHeartbeat(host)
        // Back from the background, or a reconnect: the visible session again.
        if Self.onScreen, let page = currentWindow, page.mm != nil { attachMm(page) }
        openPendingWindow()
        Task { await registerPushToken() }
        Task { await discoverVocabulary() }
    }

    /// "E.T. is open" to every connected machine: none sends a push for
    /// 60 s. An etd without `Foreground` gets the heartbeat file instead.
    private func startHeartbeat(_ host: IrohHost) {
        let last = heartbeatTask
        last?.cancel()
        // Children of the task: closeConnection waits for them before it
        // sends foreground(0), so a late foreground(60) can't land after it.
        heartbeatTask = Task {
            await last?.value
            while !Task.isCancelled {
                await withTaskGroup(of: Void.self) { group in
                    for member in [host] + self.mmHosts.values.filter({ $0 !== host }) {
                        group.addTask { await Self.markOpen(member) }
                    }
                }
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    /// The owner goes to another app (or looks at the notifications): what
    /// was on the screen is seen, and the widget gets the list.
    func leavesScreen() {
        markOpened(currentWindowID)
        feed.update(machines)
        feed.publish(leaving: true)
    }

    /// The app is in front again and still connected, maybe only for a push's
    /// answer: from now on it is open.
    func cameToScreen() {
        guard state == .connected, let connection else { return }
        startHeartbeat(connection)
        if let page = currentWindow, page.mm != nil, !isAttached(page) { attachMm(page) }
    }

    /// A script on a machine: `exec` on the machine itself, or `execOn`
    /// through the hub for a machine reached by ssh.
    func run(_ script: String, on machine: String) async throws -> (output: String, exitCode: Int) {
        let route = try route(machine)
        if let name = route.machine { return try await route.host.run(script, on: name) }
        return try await route.host.run(script)
    }

    // MARK: The etd network

    /// The member list from the hub (`Network`); again every 30 s on refresh.
    private func loadNetwork(_ hub: IrohHost) async {
        networkLoaded = Date()
        do {
            let info = try await hub.network()
            guard connection === hub else { return }
            if info != network {
                log.add("Network \(info.name): \(info.members.map { "\($0.name)\($0.isMachine ? "" : " (device)")\($0.managed ? " (managed)" : "")" }.joined(separator: ", "))")
                network = info
            }
            networkError = nil
            savePeers(info)
        } catch {
            guard connection === hub else { return }
            if networkError == nil { log.add("Network: \(error)") }
            networkError = Self.describeMm(error)
        }
    }

    /// The machines that may stand in for the saved hub next time it does
    /// not answer: the owner's machines, never a managed one, never the hub.
    private func savePeers(_ info: NetInfo) {
        let peers = info.members.map(\.peer)
            .filter { $0.mayStandIn && $0.endpointId != server.irohEndpointId }
        do {
            try peerStore.save(peers, of: server.id)
        } catch {
            log.add("Could not save the hub's peers: \(error)")
        }
    }

    /// Connects to each network machine that has no connection (one try
    /// per 15 s each), and drops machines that left the network.
    private func connectNetworkMachines() {
        guard let hub = connection else { return }
        let members = networkMachines
        for name in mmHosts.keys where !members.contains(where: { $0.name == name }) {
            log.add("\(name) left the network")
            dropMember(name)
        }
        for member in members where mmHosts[member.name] == nil && !mmConnecting.contains(member.name) {
            if let last = mmLastTry[member.name], Date().timeIntervalSince(last) < 15 { continue }
            let name = member.name
            mmConnecting.insert(name)
            mmLastTry[name] = Date()
            Task {
                // A try that outlives its hub connection must not touch the next one's.
                defer { if self.connection === hub { self.mmConnecting.remove(name) } }
                do {
                    let host = try await self.connectMember(member, hub: hub)
                    let hostName = try await host.hostName()
                    guard self.connection === hub, self.networkMachines.contains(member) else {
                        await host.close()
                        return
                    }
                    self.log.add("Connected to \(name) (\(hostName)) over iroh, \(host.pathLabel ?? "no path yet")")
                    self.mmHosts[name] = host
                    self.mmHostNames[name] = hostName
                    self.mmHostErrors[name] = nil
                    if Self.onScreen { try? await host.foreground(seconds: 60) }
                    self.startMmEvents(host, machine: name, hub: hub)
                    self.tasks.append(Task { [weak self] in
                        let error = await host.waitClosed()
                        guard let self, self.mmHosts[name] === host else { return }
                        self.log.add("\(name): connection ended: \(error)")
                        self.dropMember(name)
                        self.mmHostErrors[name] = Self.describeMm(error)
                        self.scheduleMmRefresh(name)
                    })
                    self.scheduleMmRefresh(name)
                } catch {
                    guard self.connection === hub else { return }
                    self.log.add("\(name): \(error)")
                    self.mmHostErrors[name] = Self.describeMm(error)
                    // Its row says "Connecting…" until it is listed again.
                    self.scheduleMmRefresh(name)
                }
            }
        }
    }

    /// Right after this device pairs, a machine that hasn't heard of it yet
    /// refuses it as not paired: ask again (NewDeviceRetry, Board #116).
    private func connectMember(_ member: NetMember, hub: IrohHost) async throws -> IrohHost {
        let first = Date()
        let pairedAgo = pairedAt.map { first.timeIntervalSince($0) }
        while true {
            do {
                return try await IrohLink.shared.connect(endpointId: member.endpointId, relayURL: member.relayUrls.first)
            } catch HostError.notPaired where connection === hub
                && NewDeviceRetry.askAgain(pairedAgo: pairedAgo, asking: Date().timeIntervalSince(first)) {
                log.add("\(member.name): not paired yet (this device is new to it); asking again")
                try await Task.sleep(for: .seconds(NewDeviceRetry.interval))
            }
        }
    }

    private func dropMember(_ name: String) {
        let host = mmHosts.removeValue(forKey: name)
        let feed = mmEventFeeds.removeValue(forKey: name)
        mmHostNames[name] = nil
        Task {
            await feed?.close()
            await host?.close()
        }
    }

    /// Dictation names: git repos and files on every machine.
    private func discoverMmVocabulary() async {
        let names = machines.filter { $0.error == nil && !$0.connecting }.map(\.name)
        guard !names.isEmpty else { return }
        Vocabulary.shared.setDiscoveryStatus("Searching \(names.joined(separator: ", "))…")
        let script = VocabDiscovery.searchScript
        var repos: [DiscoveredRepo] = []
        var searched: [String] = []
        for name in names {
            do {
                let output = try await run(script, on: name).output
                repos += VocabDiscovery.parse(output, localLabel: name)
                searched.append(name)
            } catch {
                log.add("Dictation name search on \(name) failed: \(error)")
            }
        }
        guard !searched.isEmpty else {
            Vocabulary.shared.setDiscoveryStatus("Search failed")
            return
        }
        Vocabulary.shared.setRepos(repos, hosts: searched)
        log.add("Dictation names: \(repos.count) repos on \(searched.joined(separator: ", "))")
    }

    private func mmConnectionEnded(_ host: IrohHost, error: any Error) {
        guard connection === host else { return }
        log.add("Connection ended: \(error)")
        closeConnection()
        state = .disconnected
        if !intentionalDisconnect { scheduleReconnect() }
    }

    /// Lists every machine's sessions (in parallel; each call is its own stream).
    /// Order: the hub, the network's machines by name, then the machines
    /// the hub reaches by ssh. A machine that fails shows its error.
    func refreshMachines() async {
        guard let host = connection, let hub = hubName else { return }
        if networkLoaded.map({ Date().timeIntervalSince($0) > 30 }) ?? true { await loadNetwork(host) }
        connectNetworkMachines()
        let networkNames = networkMachines.map(\.name)
        var names = [hub] + networkNames
        do {
            names += try await host.machines().filter { $0 != hub && $0 != hubHostName && !networkNames.contains($0) }
        } catch {
            log.add("manymux machines: \(error)")
        }
        let routes = names.map { name in Result { try route(name) } }
        let connecting = mmConnecting
        let listed = await withTaskGroup(of: (Int, MmMachine).self) { group in
            for (i, name) in names.enumerated() {
                let route = routes[i]
                let direct = networkNames.contains(name)
                group.addTask {
                    do {
                        let (host, machine) = try route.get()
                        return (i, MmMachine(name: name, sessions: try await host.mmList(machine: machine)))
                    } catch {
                        return (i, Self.unlisted(name, error, direct: direct, connecting: connecting.contains(name)))
                    }
                }
            }
            var out: [(Int, MmMachine)] = []
            for await item in group { out.append(item) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        guard connection === host else { return }
        if listed != machines { machines = listed }
        syncPages()
        publishForShare()
        if currentWindow == nil { await checkCheckpoint(host) }
    }

    /// One machine's list, after one of its events; the others stay as
    /// they are. A machine not on the screen yet gets the full list.
    private func refreshMachine(_ name: String) async {
        guard let host = connection else { return }
        guard machines.contains(where: { $0.name == name }) else {
            await refreshMachines()
            return
        }
        let direct = networkMachines.contains { $0.name == name }
        let listed: MmMachine
        do {
            let (target, machine) = try route(name)
            listed = MmMachine(name: name, sessions: try await target.mmList(machine: machine))
        } catch {
            listed = Self.unlisted(name, error, direct: direct, connecting: mmConnecting.contains(name))
        }
        guard connection === host, let i = machines.firstIndex(where: { $0.name == name }) else { return }
        if machines[i] != listed { machines[i] = listed }
        syncPages()
        publishForShare()
    }

    /// A machine that couldn't be listed: "Connecting…" while its own
    /// connection is being made (no error yet), else why.
    nonisolated private static func unlisted(_ name: String, _ error: any Error, direct: Bool, connecting: Bool) -> MmMachine {
        MmMachine(name: name, sessions: [], error: connecting ? nil : listError(error, direct: direct), connecting: connecting)
    }

    nonisolated private static func listError(_ error: any Error, direct: Bool) -> String {
        let text = describeMm(error)
        return !direct || text.hasPrefix("Not reachable") || text == "Connecting…" ? text : "Not reachable: \(text)"
    }

    /// Home: compares the hub's checkpoint with the running sessions.
    private func checkCheckpoint(_ host: IrohHost) async {
        guard let hub = hubName, let output = try? await host.run("mm checkpoint show").output else { return }
        guard connection === host else { return }
        var running: Set<String> = []
        for machine in machines {
            for session in machine.sessions {
                running.insert(machine.name == hub ? session.name : machine.name + "/" + session.name)
            }
        }
        // A machine not answering lists no sessions; its own may still run.
        let unanswered = Set(machines.filter { $0.error != nil || $0.connecting }.map(\.name))
        if let checkpoint = MmCheckpoint(show: output) {
            mmCheckpointUnread = false
            mmClosed.formIntersection(checkpoint.targets)
            let missing = checkpoint.missing(running: running).filter { saved in
                let machine = saved.target.split(separator: "/").count > 1 ? String(saved.target.prefix { $0 != "/" }) : hub
                return !mmClosed.contains(saved.target) && !unanswered.contains(machine)
            }
            mmMissing = missing.isEmpty ? nil : (checkpoint, missing)
        } else {
            if !output.hasPrefix("nothing"), !mmCheckpointUnread { log.add("Checkpoint: couldn't read `mm checkpoint show`") }
            mmCheckpointUnread = !output.hasPrefix("nothing")
            mmMissing = nil
        }
    }

    /// The Restore row's Hide: these stay closed.
    func hideMissing() {
        mmClosed.formUnion(mmMissing?.sessions.map(\.target) ?? [])
        mmMissing = nil
    }

    /// Starts the saved sessions that are not running (running ones are
    /// left alone), shows what it printed, and lists again.
    func restoreCheckpoint() {
        guard let host = connection, !mmRestoring else { return }
        mmRestoring = true
        Task {
            defer { mmRestoring = false }
            do {
                let (output, code) = try await host.run("mm checkpoint restore")
                log.add("Checkpoint restore (exit \(code)): \(output.suffix(300))")
                let text = MmCheckpoint.stripANSI(output).trimmingCharacters(in: .whitespacesAndNewlines)
                mmRestoreOutput = (text.isEmpty ? "No output" : text) + (code == 0 ? "" : "\n\n(exit \(code))")
            } catch {
                log.add("Checkpoint restore failed: \(error)")
                mmRestoreOutput = "Restore failed: \(Self.describeMm(error))"
            }
            await refreshMachines()
        }
    }

    nonisolated static func describeMm(_ error: any Error) -> String {
        switch error {
        case HostError.other(let detail), HostError.closed(let detail), HostError.unreachable(let detail): detail
        default: "\(error)"
        }
    }

    /// Events come in bursts (title changes); one list a second is enough.
    /// `machine`: only that machine's list; nil: every machine's.
    private func scheduleMmRefresh(_ machine: String? = nil) {
        if let machine { mmRefreshNames.insert(machine) } else { mmRefreshAll = true }
        guard mmRefreshTask == nil else { return }
        mmRefreshTask = Task {
            try? await Task.sleep(for: .seconds(1))
            mmRefreshTask = nil
            let all = mmRefreshAll, names = mmRefreshNames
            mmRefreshAll = false
            mmRefreshNames = []
            guard !Task.isCancelled else { return }
            if all {
                await refreshMachines()
            } else {
                for name in names.sorted() { await refreshMachine(name) }
            }
        }
    }

    /// One page per session of every machine. On Home they take the feed's
    /// order; while a session is open the order stays, and new sessions go
    /// last. The visible page stays even if a list misses it.
    private func syncPages() {
        feed.update(machines)
        // With nobody there it has connected only for a push's answer, and not
        // every machine is in the list yet: then WidgetRefresh does it.
        if Self.onScreen { feed.publish() }
        var pages: [WindowPage] = []
        var keep: Set<String> = []
        for machine in machines {
            for info in machine.sessions {
                guard keep.insert(machine.name + "/" + info.name).inserted else { continue }
                let page = mmPage(machine: machine.name, name: info.name)
                if let row = row(for: page) { take(row.transcript, for: page) }
                page.mm?.command = info.command
                if page.title != info.title { page.title = info.title }
                let program = Manymux.programName(info.command)
                if page.currentCommand != program { page.currentCommand = program }
                if page.id != currentWindowID, page.hasBell != (info.bells > 0) { page.hasBell = info.bells > 0 }
                pages.append(page)
            }
        }
        // Managed sessions that run: a page each, with no terminal under it
        // (plans/012).
        for row in feed.rows where row.managed && row.ended == nil {
            guard keep.insert(row.id).inserted else { continue }
            let page = mmPage(machine: row.machine, name: row.name)
            take(row.transcript, for: page)
            if page.currentCommand != "pi" { page.currentCommand = "pi" }
            pages.append(page)
        }
        if let current = currentWindow, !pages.contains(where: { $0 === current }) { pages.append(current) }
        for (key, page) in mmPages where !keep.contains(key) && page !== currentWindow && !isAttached(page) { mmPages[key] = nil }
        if currentWindow == nil {
            pages = ranked(pages)
            quietPages = quiet(pages)
        } else {
            let place = Dictionary(windows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            quietPages.formUnion(quiet(pages.filter { place[$0.id] == nil }))
            pages = pages.enumerated().sorted { (place[$0.element.id] ?? .max, $0.offset) < (place[$1.element.id] ?? .max, $1.offset) }.map(\.element)
        }
        if pages.map(\.id) != windows.map(\.id) { windows = pages }
        shareAgents()
    }

    /// `page`, then all others as ranked: the next swipe goes to the most
    /// urgent other session.
    private func rankRing(from page: WindowPage) {
        let others = ranked(windows.filter { $0 !== page })
        quietPages = quiet(others)
        windows = [page] + others
    }

    /// Pages in the feed's order.
    private func ranked(_ pages: [WindowPage]) -> [WindowPage] {
        let rank = Dictionary(feed.rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        func at(_ page: WindowPage) -> Int { page.mm.flatMap { rank[$0.machine + "/" + $0.name] } ?? .max }
        return pages.enumerated().sorted { (at($0.element), $0.offset) < (at($1.element), $1.offset) }.map(\.element)
    }

    private func quiet(_ pages: [WindowPage]) -> Set<WindowID> {
        Set(pages.filter { page in
            page.mm.flatMap { feed.row(machine: $0.machine, name: $0.name) }?.group == .quiet
        }.map(\.id))
    }

    private func mmPage(machine: String, name: String) -> WindowPage {
        let key = machine + "/" + name
        if let page = mmPages[key] { return page }
        nextMmID += 1
        let page = WindowPage(mm: MmPage(machine: machine, name: name), id: WindowID(nextMmID), terminal: TerminalHost(log: log))
        wire(page)
        mmPages[key] = page
        return page
    }

    /// The machine shown in the header (the visible page's).
    var mmMachineName: String? { currentWindow?.mm?.machine ?? mmMachine }

    /// Opens a session page (a tap on Home).
    func openMm(machine: String, name: String, readOnly: Bool = false) {
        mmMachine = machine
        syncPages()
        let page = mmPage(machine: machine, name: name)
        if !windows.contains(where: { $0 === page }) { windows.append(page) }
        if currentWindowID != page.id { rankRing(from: page) }
        if page.readOnly != readOnly {
            if isAttached(page) { detachMm(page) }
            page.readOnly = readOnly
        }
        if currentWindowID == page.id {
            if !isAttached(page) { attachMm(page) }
            // A new visit, also if the terminal was the last one's.
            terminalVisit = waitsAtMenu(page) ? page.id : nil
            if isReading(page) { _ = page.terminal.view.resignFirstResponder() }
            openedAgain += 1
            reader.newVisit(page.transcript)
        } else {
            currentWindowID = page.id
        }
    }

    /// Back to Home; the session keeps running.
    func showHome() {
        currentWindowID = nil
    }

    private func isAttached(_ page: WindowPage) -> Bool {
        mmAttachedPages.contains { $0 === page }
    }

    /// From `currentWindowID`'s didSet. A page still attached shows its
    /// screen at once; another paints its peek, then attaches. The page
    /// before stays attached, view-only (at most two): manymux gives a
    /// session the smallest size of its clients, so a page out of sight
    /// would keep a session shared with a desktop at this phone's width
    /// (plans/008). An attachment can't change to view-only, so it attaches
    /// again; back on the screen, it attaches again to type. Back to Home
    /// detaches all.
    fileprivate func mmCurrentChanged() {
        guard let page = currentWindow, page.mm != nil else {
            for attached in mmAttachedPages {
                detachMm(attached)
                attached.readOnly = false
            }
            Task { await refreshMachines() }
            return
        }
        mmMachine = page.mm?.machine
        for before in mmAttachedPages where before !== page && before.id != pinnedWindowID && !before.readOnly && before.mm?.watching == false {
            attachMm(before, watching: true)
        }
        if isAttached(page), page.mm?.watching == false {
            mmAttachedPages.removeAll { $0 === page }
            mmAttachedPages.append(page)
            mmResized()
        } else if isAttached(page) {
            // Its live screen stays until the attach to type repaints it.
            attachMm(page)
        } else {
            attachMm(page)
            paintPeek(page)
        }
        prefetchPeeks(around: page)
    }

    // MARK: - Pin beside (iPad, plans/008)

    /// Shows a session beside the current one.
    func pinBeside(machine: String, name: String) {
        guard canPin, let current = currentWindow else { return }
        let page = mmPage(machine: machine, name: name)
        guard page !== current, !page.isManaged else { return }
        if !windows.contains(where: { $0 === page }) { windows.append(page) }
        pinnedWindowID = page.id
    }

    func unpin() {
        pinnedWindowID = nil
    }

    /// The pinned session to the left, with the key row; the current one
    /// beside it.
    func swapPinned() {
        guard pinnedWindowID != nil else { return }
        currentWindowID = pinnedWindowID
    }

    /// The pinned session attaches to type, at its pane's size; the one
    /// pinned before is like any page before the current one.
    private func pinnedChanged(from old: WindowID?) {
        pinnedSize = nil
        pinnedResizeTask?.cancel()
        guard currentWindowID != nil else { return }
        if let old, old != currentWindowID, let page = windows.first(where: { $0.id == old }),
           isAttached(page), !page.readOnly, page.mm?.watching == false {
            attachMm(page, watching: true)
        }
        guard let page = pinnedWindow, page.mm != nil else { return }
        if !isAttached(page) {
            attachMm(page)
            paintPeek(page)
        } else if page.mm?.watching == true {
            attachMm(page)
        }
    }

    /// The cached screen now, then a fresh one, until the attach's first output.
    private func paintPeek(_ page: WindowPage) {
        guard let link = page.mm, !page.isManaged, let (host, machine) = try? route(link.machine) else { return }
        if let screen = link.peek {
            page.terminal.setSize(cols: screen.cols, rows: screen.rows)
            page.terminal.reset(with: screen.bytes)
        }
        let generation = link.generation
        let name = link.name
        Task {
            guard let screen = try? await host.mmPeek(machine: machine, names: [name]).first else { return }
            link.peek = screen
            guard link.generation == generation, link.awaitingOutput else { return }
            page.terminal.setSize(cols: screen.cols, rows: screen.rows)
            page.terminal.reset(with: screen.bytes)
        }
    }

    /// Peeks of the sessions on either side in the ring, so the next swipe
    /// paints at once.
    private func prefetchPeeks(around page: WindowPage) {
        let ring = ring
        guard ring.count > 1, let i = ring.firstIndex(where: { $0 === page }) else { return }
        let neighbours = [ring[(i + 1) % ring.count], ring[(i - 1 + ring.count) % ring.count]]
            .filter { !isAttached($0) && !$0.isManaged }
        var byMachine: [String: [WindowPage]] = [:]
        for neighbour in neighbours where neighbour.mm != nil {
            if byMachine[neighbour.mm!.machine]?.contains(where: { $0 === neighbour }) == true { continue }
            byMachine[neighbour.mm!.machine, default: []].append(neighbour)
        }
        for (machine, pages) in byMachine {
            guard let (host, api) = try? route(machine) else { continue }
            let names = pages.map(\.name)
            Task {
                guard let screens = try? await host.mmPeek(machine: api, names: names) else { return }
                for screen in screens {
                    pages.first { $0.name == screen.name }?.mm?.peek = screen
                }
            }
        }
    }

    /// Forgets a page's attachment; returns it so the caller can detach it.
    @discardableResult
    fileprivate func releaseMm(_ page: WindowPage) -> MmAttachHandle? {
        guard let link = page.mm else { return nil }
        link.generation = nil
        link.task?.cancel()
        link.task = nil
        link.input?.close()
        link.input = nil
        link.sentSize = nil
        link.awaitingOutput = false
        link.watching = false
        let attachment = link.attachment
        link.attachment = nil
        mmAttachedPages.removeAll { $0 === page }
        return attachment
    }

    private func detachMm(_ page: WindowPage) {
        guard let attachment = releaseMm(page) else { return }
        log.add("Detached \(page.mm?.machine ?? "")/\(page.name)")
        Task { await attachment.detach() }
    }

    /// `watching`: view-only, with no scrollback, for the page before the
    /// current one (`mmCurrentChanged`).
    private func attachMm(_ page: WindowPage, watching: Bool = false) {
        // A managed session has no manymux session: attaching to its name
        // could make one (plans/012).
        guard let hub = connection, let link = page.mm, !page.isManaged, state == .connected else { return }
        let host: IrohHost, machine: String?
        do {
            (host, machine) = try route(link.machine)
        } catch {
            flash("\(link.machine): \(Self.describeMm(error))")
            if currentWindowID == page.id { currentWindowID = nil }
            return
        }
        detachMm(page)
        mmAttachedPages.append(page)
        // The current, the pinned and the one before stay.
        let cap = pinnedWindowID == nil ? 2 : 3
        while mmAttachedPages.count > cap,
              let oldest = mmAttachedPages.first(where: { $0 !== page && $0.id != currentWindowID && $0.id != pinnedWindowID }) {
            detachMm(oldest)
            oldest.readOnly = false
        }
        let generation = UUID()
        link.generation = generation
        link.awaitingOutput = true
        link.watching = watching
        let input = SessionInput()
        link.input = input
        let size = (page.id == pinnedWindowID ? pinnedSize : nil) ?? terminalSize
            ?? (cols: page.terminal.terminal.cols, rows: page.terminal.terminal.rows)
        let name = link.name
        let readOnly = page.readOnly || watching
        log.add("Attaching \(link.machine)/\(name) \(size.cols)x\(size.rows)\(watching ? " watching" : readOnly ? " view-only" : "")")
        link.task = Task {
            do {
                let attachment = try await host.mmAttach(machine: machine, name: name, cols: size.cols, rows: size.rows,
                                                         history: watching ? 0 : 2500, readOnly: readOnly)
                guard link.generation == generation else {
                    await attachment.detach()
                    return
                }
                link.attachment = attachment
                link.sentSize = size
                link.sessionSize = (attachment.cols, attachment.rows)
                page.terminal.setSize(cols: attachment.cols, rows: attachment.rows)
                // One writer, so what is typed stays in order.
                Task {
                    await input.run { try await attachment.write($0) }
                    // A write failed: this ends the stream, and it attaches again.
                    if link.generation == generation { await attachment.detach() }
                }
                while true {
                    let output = try await attachment.next()
                    guard link.generation == generation else { return }
                    link.retries = 0
                    if !handleMm(output, page: page) { return }
                }
            } catch {
                guard link.generation == generation else { return }
                mmAttachEnded(page, hub: hub, error: error)
            }
        }
    }

    /// One output of the attached session; false after `exit`.
    private func handleMm(_ output: MmOut, page: WindowPage) -> Bool {
        guard let link = page.mm else { return false }
        switch output {
        case .history(let bytes), .data(let bytes):
            if link.awaitingOutput {
                // The peek was a stand-in; the attach repaints from scratch.
                link.awaitingOutput = false
                page.terminal.reset(with: [])
            }
            page.terminal.feed(bytes)
        case .resync(let bytes):
            link.awaitingOutput = false
            page.terminal.reset(with: bytes)
        case .size(let cols, let rows):
            link.sessionSize = (cols, rows)
            page.terminal.setSize(cols: cols, rows: rows)
        case .event:
            scheduleMmRefresh(link.machine)
        case .renamed(let name, let refused):
            if let name {
                log.add("Renamed \(link.name) → \(name)")
                reader.renamed(link.name, to: name, on: link.machine)
                presetRenamed(link.name, to: name, on: link.machine)
                mmPages[link.machine + "/" + link.name] = nil
                link.name = name
                page.name = name
                mmPages[link.machine + "/" + name] = page
                scheduleMmRefresh(link.machine)
            } else {
                flash("Rename refused: \(refused ?? "?")")
            }
        case .exit(let code):
            log.add("\(link.machine)/\(link.name) exited (\(code))")
            flash("\(link.name) ended (\(code))")
            releaseMm(page)
            page.readOnly = false
            mmPages[link.machine + "/" + link.name] = nil
            if currentWindowID == page.id { currentWindowID = nil }
            if pinnedWindowID == page.id { pinnedWindowID = nil }
            windows.removeAll { $0 === page }
            Task { await refreshMachines() }
            return false
        }
        return true
    }

    /// The attach stream failed. A lost connection reconnects (and attaches
    /// again); a closed stream on a live connection attaches again, up to
    /// three times; anything else goes back to Home.
    private func mmAttachEnded(_ page: WindowPage, hub: IrohHost, error: any Error) {
        log.add("Attach \(page.name) ended: \(error)")
        releaseMm(page)
        guard connection === hub, state == .connected, let link = page.mm else { return }
        if case HostError.closed = error, link.retries < 3 {
            link.retries += 1
            Task {
                try? await Task.sleep(for: .seconds(1))
                if self.currentWindow === page, !self.isAttached(page) { self.attachMm(page) }
            }
            return
        }
        flash("\(page.name): \(Self.describeMm(error))")
        if currentWindowID == page.id {
            page.readOnly = false
            currentWindowID = nil
        }
    }

    /// The view changed size: ask the session for it (not view-only). The
    /// answer (`size`) sets the terminal. nil: the current page.
    fileprivate func mmResized(_ which: WindowPage? = nil) {
        guard let page = which ?? currentWindow, let link = page.mm, let attachment = link.attachment, !link.watching,
              let size = page.id == pinnedWindowID ? pinnedSize : terminalSize else { return }
        if page.readOnly || link.sentSize.map({ $0 == size }) == true {
            // Not asking: keep showing the session's size.
            if let taken = link.sessionSize { page.terminal.setSize(cols: taken.cols, rows: taken.rows) }
            return
        }
        link.sentSize = size
        log.add("Resize \(link.name) \(size.cols)x\(size.rows)")
        Task {
            do { try await attachment.resize(cols: size.cols, rows: size.rows) } catch { log.add("Resize failed: \(error)") }
        }
    }

    /// One machine connection's feed (`machine`: its name here). A node
    /// also reports the machines it watches; each event is taken from the
    /// feed of the machine it happened on, so a bell counts once.
    private func startMmEvents(_ host: IrohHost, machine: String, hub: IrohHost) {
        let alive = { [weak self] in
            guard let self, self.connection === hub else { return false }
            return host === hub || self.mmHosts[machine] === host
        }
        tasks.append(Task {
            while !Task.isCancelled, alive() {
                do {
                    let feed = try await host.mmEvents()
                    guard alive() else {
                        await feed.close()
                        return
                    }
                    self.mmEventFeeds[machine] = feed
                    while true {
                        var event = try await feed.next()
                        if host === hub {
                            // The hub's own events, and those of the machines it reaches by ssh.
                            if event.machine == self.hubHostName { event.machine = machine }
                            if self.networkMachines.contains(where: { $0.name == event.machine })
                                || self.mmHostNames.values.contains(event.machine) { continue }
                        } else {
                            guard event.machine == self.mmHostNames[machine] || event.machine == machine else { continue }
                            event.machine = machine
                        }
                        self.mmEvent(event)
                    }
                } catch {
                    guard alive() else { return }
                    self.log.add("manymux events (\(machine)): \(error)")
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        })
    }

    /// A bell sets the page's dot (no list); a session that started, ended
    /// or changed its title lists its machine again.
    private func mmEvent(_ event: MmEventInfo) {
        switch event.kind {
        case .bell, .notify:
            // The attached session's own bell arrives in its output.
            let page = mmPages[event.machine + "/" + event.session]
            if let page, isAttached(page) { break }
            if let page, windows.contains(where: { $0 === page }) {
                bellRang(in: page)
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                flash("\(event.machine)/\(event.session) needs you")
                scheduleMmRefresh(event.machine)
            }
        case .titleChanged, .exited, .started:
            scheduleMmRefresh(event.machine)
        }
    }

    func flash(_ text: String) {
        mmNotice = text
        Task {
            try? await Task.sleep(for: .seconds(4))
            if mmNotice == text { mmNotice = nil }
        }
    }

    // MARK: Spawn, rename, end, paste

    func start(on machine: String, folder: String?, command: [String], name: String?) async throws -> String {
        let size = terminalSize ?? (cols: 80, rows: 24)
        do {
            let (host, api) = try route(machine)
            let got = try await host.mmSpawn(machine: api, name: name, command: command, folder: folder,
                                             cols: size.cols, rows: size.rows)
            // Without the words for an agent: the log can be shared.
            log.add("Spawned \(machine)/\(got): \(command.first ?? "shell")\(folder.map { " in \($0)" } ?? "")")
            await refreshMachines()
            return got
        } catch {
            log.add("Spawn on \(machine) failed: \(error)")
            throw error
        }
    }

    /// The attached page renames through its attachment (the answer updates
    /// the page); others through `mmRename`.
    func renameMm(machine: String, name: String, to newName: String) {
        let newName = Manymux.sessionName(newName)
        guard !newName.isEmpty, newName != name, !Live.isManaged(name) else { return }
        if let link = mmAttachedPages.compactMap(\.mm).first(where: { $0.machine == machine && $0.name == name }),
           !link.watching, let attachment = link.attachment {
            Task {
                do { try await attachment.rename(to: newName) } catch { flash("Rename failed: \(Self.describeMm(error))") }
            }
            return
        }
        Task {
            do {
                let (host, api) = try route(machine)
                try await host.mmRename(machine: api, name: name, to: newName)
                reader.renamed(name, to: newName, on: machine)
                presetRenamed(name, to: newName, on: machine)
            } catch {
                flash("Rename failed: \(Self.describeMm(error))")
            }
            await refreshMachines()
        }
    }

    /// Ends the session (kills its program). An attached page gets `exit`.
    func endMm(machine: String, name: String) {
        // A managed session is no manymux session (plans/012).
        guard !Live.isManaged(name) else { return closeManaged(machine: machine, name: name) }
        Task {
            do {
                let (host, api) = try route(machine)
                try await host.mmKill(machine: api, name: name)
                log.add("Ended \(machine)/\(name)")
                mmClosed.insert(machine == hubName ? name : machine + "/" + name)
            } catch {
                flash("Couldn't end \(name): \(Self.describeMm(error))")
            }
            await refreshMachines()
        }
    }

    /// Images go in manymux's PASTE frame: the session's machine saves the
    /// file and types its path, and Claude sees it inline.
    fileprivate func pasteMm(_ data: Data, ext: String, to page: WindowPage) {
        let ext = ext.lowercased() == "jpeg" ? "jpg" : ext.lowercased()
        Task {
            if let attachment = page.mm?.attachment, !page.readOnly {
                uploadStatus = "Sending image…"
                do {
                    try await attachment.paste(kind: ext, bytes: data)
                    log.add("Pasted \(data.count) bytes (\(ext)) into \(page.name)")
                    flashUpload(isReading(page) ? "Image sent" + Self.withNext : "Image sent to \(page.name)")
                } catch {
                    log.add("Paste failed: \(error)")
                    flashUpload("Couldn't send: \(Self.describeMm(error))")
                }
            } else {
                flashUpload(page.readOnly ? "View only" : "\(page.name) isn't attached")
            }
        }
    }
}

// MARK: - The share extension (PLAN-files F7)

extension SessionController {
    /// The machines the share extension offers: the hub and the network's
    /// machines, each with its own endpoint (the extension connects to it
    /// directly), and their sessions. Then sends what the extension left.
    func publishForShare() {
        guard let hubName, let hub = hubEndpoint else { return }
        let shared: [ShareStore.Machine] = machines.compactMap { machine in
            let endpoint: (id: String, relay: String?)
            if machine.name == hubName {
                endpoint = (hub.endpointId, hub.relayURL)
            } else if let member = networkMachines.first(where: { $0.name == machine.name }) {
                // The relay the app connects it with (connectMember), Board #195.
                endpoint = (member.endpointId, member.relayUrls.first)
            } else {
                return nil // reached by ssh through the hub: no sendFiles there
            }
            return ShareStore.Machine(name: machine.name, endpointId: endpoint.id, relayURL: endpoint.relay,
                                      sessions: machine.sessions.map { ShareStore.Session(name: $0.name, title: $0.title) },
                                      board: machine.name == hubName)
        }
        ShareStore.saveMachines(shared)
        sendShareOutbox()
    }

    /// The ranked agents: the share extension shows them first.
    fileprivate func shareAgents() {
        guard !machines.isEmpty else { return }
        let agents = feed.picks.map { ShareStore.Agent(machine: $0.machine, session: $0.name, title: $0.title, place: $0.place) }
        guard agents != sharedAgents else { return }
        sharedAgents = agents
        ShareStore.saveAgents(agents)
    }

    /// Large files the share extension left in the App Group: each job is
    /// sent once its machine is connected, then deleted. A job that failed
    /// this run waits for Retry (Files) or the next launch; one that can't
    /// be read now is kept, and shown in Files.
    func sendShareOutbox() {
        guard reloadOutbox() else { return }
        for entry in outbox {
            guard let job = entry.job else { continue }
            if entry.state == .empty {
                try? ShareStore.removeJob(entry)
                continue
            }
            guard case .ready(let files) = entry.state,
                  !shareJobsSending.contains(entry.id), shareFailures[entry.id] == nil else { continue }
            // Not connected yet: the next refresh tries again.
            guard let route = try? route(job.machine), route.machine == nil else { continue }
            shareJobsSending.insert(entry.id)
            let label = entry.label ?? "files"
            let place = job.machine + (job.session.map { "/" + $0 } ?? "")
            log.add("Share outbox: sending \(label) to \(place)")
            startSend(files, label: label, to: job.machine, session: job.session) { [self] result in
                shareJobsSending.remove(entry.id)
                switch result {
                case .success(let sent)?:
                    do {
                        try ShareStore.removeJob(entry)
                    } catch {
                        log.add("Share outbox: sent, but couldn't delete \(entry.id): \(error)")
                    }
                    if !sent.typed, let session = job.session,
                       let page = windows.first(where: { $0.mm?.machine == job.machine && $0.mm?.name == session }) {
                        send(Array((sent.paths.map(Self.shellQuoted).joined(separator: " ") + " ").utf8), to: page)
                    }
                    flashUpload("\(label) sent to \(place)")
                case .failure(let error)?:
                    shareFailures[entry.id] = Self.describeMm(error)
                    flashUpload("Couldn't send \(label): \(Self.describeMm(error))")
                case nil:
                    shareFailures[entry.id] = "Cancelled"
                }
                reloadOutbox()
            }
        }
    }

    /// Reads the outbox again; false when it can't be read (nothing is
    /// deleted or sent then).
    @discardableResult
    func reloadOutbox() -> Bool {
        do {
            outbox = try ShareStore.jobs()
            outboxError = nil
            return true
        } catch {
            log.add("Share outbox: can't list it: \(error)")
            outboxError = "The outbox can't be read now: \(error.localizedDescription)"
            return false
        }
    }

    /// Files: Retry on a job that failed this run.
    func retryShare(_ entry: OutboxEntry) {
        shareFailures[entry.id] = nil
        sendShareOutbox()
    }

    /// Files: Discard deletes the job and its files.
    func discardShare(_ entry: OutboxEntry) {
        do {
            try ShareStore.removeJob(entry)
            shareFailures[entry.id] = nil
            log.add("Share outbox: discarded \(entry.id)")
        } catch {
            flashUpload("Couldn't discard it: \(error.localizedDescription)")
        }
        reloadOutbox()
    }
}

/// A send of files from this device (plans/006): its progress for the bar,
/// and its own connection, which Cancel closes.
@MainActor @Observable
final class PhoneSend: Identifiable {
    let label: String
    let machine: String
    private(set) var done: UInt64 = 0
    private(set) var total: UInt64 = 0
    /// "direct" or "relay", once connected.
    var path: String?
    @ObservationIgnored var cancelled = false
    @ObservationIgnored var host: IrohHost?
    @ObservationIgnored var task: Task<Void, Never>?

    init(label: String, machine: String) {
        self.label = label
        self.machine = machine
    }

    /// 0…1, nil before the size is known.
    var fraction: Double? { total == 0 ? nil : Double(done) / Double(total) }

    func progress(done: UInt64, total: UInt64) {
        self.done = done
        self.total = total
        if let host { path = host.pathLabel }
    }
}


// MARK: - The etd network screen (PLAN-network §4.7)

extension SessionController {
    /// The member list again, for the Network screen.
    func reloadNetwork() async {
        guard let hub = connection else { return }
        await loadNetwork(hub)
    }

    /// An invite link from the hub: `machine` for `etd join <link>`, else a phone or tablet.
    func invite(machine: Bool) async throws -> String {
        guard let hub = connection else { throw SummaryError.notConnected }
        let url = try await hub.invite(machine: machine)
        log.add("Invite (\(machine ? "machine" : "device")) from \(hubName ?? server.host)")
        return url
    }
}
