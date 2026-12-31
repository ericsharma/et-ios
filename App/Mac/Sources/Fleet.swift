import AppKit
import struct EtLink.AgentProfile
import ETCore
import Foundation
import Observation
import UserNotifications

/// A session on a machine, as windows and the sidebar address it.
struct SessionRef: Hashable, Codable, Sendable, Identifiable {
    var machine: String
    var name: String
    var id: String { machine + "/" + name }
}

extension SessionRef {
    init(_ row: AgentFeed.Row) { self.init(machine: row.machine, name: row.name) }
}

extension NicknameTarget {
    static func session(_ ref: SessionRef) -> Self { .session(machine: ref.machine, name: ref.name) }
}

/// App-wide state: the paired hub, every machine's sessions, and the
/// attached terminals: what SessionController is on iOS (PLAN-mac §3).
///
/// Routing is the same as on iOS: the hub and the network's machines answer
/// for themselves (`machine: nil` on their own connection); machines the hub
/// reaches by ssh go through the hub by name.
@MainActor @Observable
final class Fleet: CopilotDesk {
    enum Phase: Equatable {
        case unpaired
        case connecting(String)
        case ready
        case failed(String)
    }

    private(set) var hub: ServerConfig?
    private(set) var phase: Phase = .unpaired
    private(set) var machines: [MmMachine] = [] {
        didSet {
            for machine in machines where machine.error == nil && !machine.connecting {
                reader.keep(machine.sessions.map(\.name), on: machine.name)
            }
            rerank()
        }
    }
    /// Every session, ranked by who needs the owner: the sidebar.
    @ObservationIgnored private(set) lazy var feed = AgentFeed(logbook: logbook, archive: { [weak self] in self?.archiveHost() },
                                                               log: { [weak self] in self?.log.add($0) })
    @ObservationIgnored private(set) lazy var watches = TerminalWatches(hosts: { [weak self] in self?.directHosts() ?? [:] },
                                                                        say: { [weak self] in self?.flash($0) })
    /// Watch for this…, from a terminal's menu (Board #353).
    var watchRequest: WatchRequest?
    @ObservationIgnored private(set) lazy var logbook = Logbook(
        archive: { [weak self] in self?.archiveHost() }, hosts: { [weak self] in self?.directHosts() ?? [:] },
        log: { [weak self] in self?.log.add($0) })
    /// Which sessions show as a page, and the messages being written there.
    let reader = Reader()
    /// Where + can start an agent.
    let projects = ProjectStore()
    /// The first news of the agents is here, or late: the list can show.
    @ObservationIgnored private var ranked = false
    private(set) var network: NetInfo?
    private(set) var hubName: String?
    /// Copilot's steps per session, and its words per session (CopilotStore).
    @ObservationIgnored let copilot = CopilotStore()
    /// Saved sessions not running (`mm checkpoint show` on the hub), for
    /// the sidebar's Restore row.
    private(set) var closedSessions = ClosedSessionsState()
    @ObservationIgnored private var checkpointRead: Date?
    private(set) var mmRestoring = false
    /// What the last `mm checkpoint restore` printed, until dismissed.
    var mmRestoreOutput: String?
    /// A short message at the bottom of the window (spawn failed, bell…).
    private(set) var notice: String?
    /// A session to show (a tapped notification, an agent that has moved on);
    /// the front window takes it.
    var requestedRef: SessionRef?
    /// A task or a Confirm for the Board window to show (an `et://` link, a
    /// card's Read more); the Board takes it.
    var boardRequest: AppRoute?
    /// The menu bar's New Agent…: the front main window opens its sheet.
    var newAgentRequested = false
    /// File sends in progress, and finished machine sends still showing
    /// their paths (PLAN-files F5).
    private(set) var sends: [FileSend] = []
    /// Files waiting for a machine: File → Send File…, or a drop on the Dock
    /// icon. The Send Files window shows them.
    var pendingSend: [URL] = []
    let log = DebugLog()

    /// Attached (or attaching) sessions. The newest few stay attached so
    /// switching back is instant; older ones detach.
    private(set) var terminals: [SessionRef: SessionTerminal] = [:]
    /// View-only windows' terminals (plans/007), attached read-only while
    /// such a window shows them.
    @ObservationIgnored private var viewOnlyTerminals: [SessionRef: SessionTerminal] = [:]
    private var recent: [SessionRef] = []
    private static let keepAttached = 4

    private var hubHost: IrohHost?
    private var hubHostName: String?
    private var mmHosts: [String: IrohHost] = [:]
    private var mmHostNames: [String: String] = [:]
    private var mmHostErrors: [String: String] = [:]
    private var mmConnecting: Set<String> = []
    private var mmLastTry: [String: Date] = [:]
    /// When this app paired with its Mac's etd (Setup, Join): the other
    /// machines hear of it a moment later (NewDeviceRetry).
    private var pairedAt: Date?
    private var feeds: [String: MmEventFeed] = [:]
    private var tasks: [Task<Void, Never>] = []
    /// Tells the machines that E.T. is open (`startOpenSignal`).
    private var openTask: Task<Void, Never>?

    private var networkLoaded: Date?
    private var refreshTask: Task<Void, Never>?
    private var refreshAll = false
    private var refreshNames: Set<String> = []
    private var reconnectAttempt = 0
    private var reconnectTask: Task<Void, Never>?

    private static let storeURL: URL = {
        return AppDirectory.url.appendingPathComponent("hub.json")
    }()

    init() {
        if let data = try? Data(contentsOf: Self.storeURL),
           let saved = try? JSONDecoder().decode(ServerConfig.self, from: data) {
            hub = saved
        }
        IrohLink.shared.start { [log] line in Task { @MainActor in log.add(line) } }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wokeUp() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.holdOnlyWhileUsed()
                Task { await self?.newsInSession() }
                // In front again: open now, not at the next tick.
                if let self, let hub = self.hubHost { self.startOpenSignal(hub) }
            }
        }
        for name in [NSApplication.didResignActiveNotification, NSApplication.willTerminateNotification] {
            let quitting = name == NSApplication.willTerminateNotification
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    for terminal in self.terminals.values { if let visit = terminal.visit { self.left(visit.page) } }
                    self.notOpen(quitting: quitting)
                }
            }
        }
        if hub != nil { connect() }
    }

    // MARK: - The hub (this Mac's etd, paired by Setup)

    /// The app paired with an etd (its own Mac's): save it and connect.
    func adopt(name: String, endpointId: String, relayURL: String?) {
        var server = ServerConfig(name: name, host: name)
        server.irohEndpointId = endpointId
        server.irohRelayURL = relayURL
        save(server)
        pairedAt = Date()
        connect()
    }

    /// Forgets the hub (this Mac stays a member of the network until `etd revoke`).
    func unpair() {
        disconnect()
        hub = nil
        try? FileManager.default.removeItem(at: Self.storeURL)
        phase = .unpaired
    }

    private func save(_ server: ServerConfig) {
        hub = server
        do {
            try JSONEncoder().encode(server).write(to: Self.storeURL, options: .atomic)
        } catch {
            log.add("Could not save the hub: \(error)")
        }
    }

    // MARK: - Connection

    func connect() {
        guard let hub, let endpoint = hub.irohEndpointId else {
            phase = .unpaired
            return
        }
        disconnect()
        phase = .connecting("Connecting to \(hub.name)…")
        let task = Task {
            do {
                let host = try await IrohLink.shared.connect(endpointId: endpoint, relayURL: hub.irohRelayURL)
                guard !Task.isCancelled else {
                    await host.close()
                    return
                }
                hubHost = host
                log.add("Connected to \(hub.name), \(host.pathLabel ?? "no path yet")")
                try await start(host)
            } catch {
                guard !Task.isCancelled else { return }
                log.add("Connect failed: \(error)")
                phase = .failed(Self.describe(error))
                scheduleReconnect()
            }
        }
        tasks.append(task)
    }

    /// This Mac's path to a machine: "direct", "relay", or nil without a
    /// connection (plans/007).
    func path(of machine: String) -> String? {
        machine == hubName ? hubHost?.pathLabel : mmHosts[machine]?.pathLabel
    }

    // MARK: - "E.T. is open" (R1 #5, #7 of the iPhone)

    /// While E.T. is the front app and in use, the machines send no pushes
    /// to the phone: each machine is told every 20 s, together, as children
    /// of one task, so `notOpen` can wait for the last one before it says
    /// the opposite.
    private func startOpenSignal(_ host: IrohHost) {
        let last = openTask
        last?.cancel()
        openTask = Task { [weak self] in
            await last?.value
            while !Task.isCancelled {
                guard let self, self.hubHost === host else { return }
                if NSApp.isActive, Self.idleSeconds < 60 {
                    let hosts = [host] + self.mmHosts.values.filter { $0 !== host }
                    await withTaskGroup(of: Void.self) { group in
                        for member in hosts { group.addTask { await member.markOpen() } }
                    }
                }
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    /// E.T. is no longer in front (or quits): every machine may push again
    /// at once. Quitting waits for that up to 2 s.
    private func notOpen(quitting: Bool) {
        guard let hub = hubHost else { return }
        let loop = openTask
        loop?.cancel()
        openTask = nil
        let hosts = [hub] + mmHosts.values.filter { $0 !== hub }
        let told = Task.detached {
            await loop?.value
            await withTaskGroup(of: Void.self) { group in
                for host in hosts { group.addTask { await host.markClosed() } }
            }
        }
        if quitting {
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                await told.value
                done.signal()
            }
            _ = done.wait(timeout: .now() + 2)
        } else {
            // Back in front: open again from the next tick.
            Task { [weak self] in
                await told.value
                guard let self, self.hubHost === hub else { return }
                self.startOpenSignal(hub)
            }
        }
    }

    func disconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        openTask?.cancel()
        openTask = nil
        for task in tasks { task.cancel() }
        tasks = []
        refreshTask?.cancel()
        refreshTask = nil
        for terminal in terminals.values { terminal.detach() }
        for terminal in viewOnlyTerminals.values { terminal.detach() }
        let hosts = Array(mmHosts.values) + [hubHost].compactMap { $0 }
        let oldFeeds = Array(feeds.values)
        Task {
            for feed in oldFeeds { await feed.close() }
            for host in hosts { await host.close() }
        }
        hubHost = nil
        mmHosts = [:]
        mmHostNames = [:]
        mmConnecting = []
        feeds = [:]
    }

    /// Machines answer in well under a second; one that is asleep never does.
    /// A visible terminal needs its machine to attach; a hidden one attaches
    /// again when it is shown (`terminal(for:)`).
    private func waitForMachines() async {
        let needed = Set(terminals.values.filter(\.isVisible).map(\.ref.machine))
        let started = Date()
        while !Task.isCancelled,
              StartWait.keepWaiting(waited: Date().timeIntervalSince(started), connecting: mmConnecting, needed: needed) {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func start(_ host: IrohHost) async throws {
        phase = .connecting("Loading machines…")
        let hostName = try await host.hostName()
        hubHostName = hostName
        await loadNetwork(host)
        hubName = network?.members.first { $0.endpointId == hub?.irohEndpointId }?.name ?? hostName
        connectNetworkMachines()
        // Give the network machines a moment, so the first list has them; a
        // late one joins it when it connects (scheduleRefresh).
        await waitForMachines()
        // The list opens in the right order: up to a second for the first
        // news of the agents.
        let asked = Date()
        Task { await newsInSession() }
        await refreshMachines()
        while !feed.loaded, Date().timeIntervalSince(asked) < 1 { try? await Task.sleep(for: .milliseconds(50)) }
        guard hubHost === host else { return }
        ranked = true
        rerank()
        phase = .ready
        reconnectAttempt = 0
        tasks.append(Task { [weak self] in
            let error = await host.waitClosed()
            self?.hubClosed(host, error: error)
        })
        startEvents(host, machine: hubName ?? hostName)
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled, self.hubHost === host else { return }
                await self.refreshMachines()
            }
        })
        // Dictation names: the repos and files on every machine.
        Task { await discoverVocabulary() }
        // The agents' news, while a window is on the screen.
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, self.hubHost === host else { return }
                if self.isOnScreen { await self.newsInSession() }
            }
        })
        startOpenSignal(host)
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                self?.holdOnlyWhileUsed()
                try? await Task.sleep(for: .seconds(5))
            }
        })
        for (ref, terminal) in terminals where recent.contains(ref) { reattach(terminal) }
    }

    private func hubClosed(_ host: IrohHost, error: any Error) {
        guard hubHost === host else { return }
        log.add("Connection ended: \(error)")
        phase = .failed(Self.describe(error))
        disconnect()
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard hub != nil, reconnectTask == nil else { return }
        let delays = [1, 2, 5, 10, 30]
        let delay = delays[min(reconnectAttempt, delays.count - 1)]
        reconnectAttempt += 1
        reconnectTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            reconnectTask = nil
            connect()
        }
    }

    private func wokeUp() {
        guard hub != nil else { return }
        log.add("Woke from sleep: reconnecting")
        reconnectAttempt = 0
        connect()
    }

    // MARK: - Routing

    private func route(_ machine: String) throws -> (host: IrohHost, machine: String?) {
        guard let hub = hubHost else { throw HostError.unreachable("Not connected") }
        if machine == hubName { return (hub, nil) }
        guard networkMachines.contains(where: { $0.name == machine }) else { return (hub, machine) }
        guard let host = mmHosts[machine] else {
            throw HostError.unreachable(isFirstConnect(machine) ? "Connecting…" : "Not reachable: \(mmHostErrors[machine] ?? "not connected")")
        }
        return (host, nil)
    }

    /// A network machine's connection is being made, and no try has failed
    /// yet. One that is asleep is asked again every 30 s: it keeps its error
    /// meanwhile.
    private func isFirstConnect(_ machine: String) -> Bool {
        mmConnecting.contains(machine) && mmHostErrors[machine] == nil
    }

    func direct(_ machine: String) throws -> IrohHost {
        let (host, hop) = try route(machine)
        guard hop == nil else { throw HostError.other("\(machine) is not in the etd network") }
        return host
    }

    /// The managed sessions that run on this Mac's etd now: a restart of etd
    /// ends them (Board #401). 0 from an etd without managed sessions; nil:
    /// E.T. could not ask (not paired, or not connected within 15 s).
    func runningManagedSessions() async -> Int? {
        guard hub != nil else { return nil }
        for _ in 0..<30 where hubHost == nil { try? await Task.sleep(for: .milliseconds(500)) }
        guard let host = hubHost else { return nil }
        do {
            return try await host.liveManaged()?.sessions.filter { $0.state == "running" }.count ?? 0
        } catch {
            log.add("etd's managed sessions: \(Self.describe(error))")
            return nil
        }
    }

    /// The ports of agents' machines opened on this Mac (Board #452).
    @ObservationIgnored private(set) lazy var localPorts = LocalPorts(log: { [weak self] in self?.log.add($0) })

    /// An agent's link to its machine's localhost (Board #452): asked once,
    /// then that port of `machine` opens on a port of this Mac's loopback,
    /// and the default browser shows it.
    func openLocalLink(_ url: URL, machine: String, session: String) {
        guard let port = LocalLink.port(url) else { return }
        let ask = NSAlert()
        ask.messageText = LocalLink.question(port: port, machine: machine, device: "Mac")
        ask.informativeText = LocalLink.detail
        ask.addButton(withTitle: "Open")
        ask.addButton(withTitle: "Cancel")
        guard ask.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do {
                guard let host = directHosts()[machine] else { throw LocalPorts.Failure(errorDescription: "\(machine) is not connected") }
                NSWorkspace.shared.open(try await localPorts.open(url, port: port, machine: machine, session: session, host: host))
            } catch {
                log.add("Local port: \(machine):\(port): \(error.localizedDescription)")
                let failed = NSAlert()
                failed.messageText = "The link did not open"
                failed.informativeText = LocalLink.error(error.localizedDescription, machine: machine)
                failed.runModal()
            }
        }
    }

    /// Every machine with its own connection (hub and network machines),
    /// by name: the Shared Files list asks each.
    func directHosts() -> [String: IrohHost] {

        var hosts = mmHosts
        if let hubHost, let hubName { hosts[hubName] = hubHost }
        return hosts
    }

    /// The Logbook's archive machine (PLAN-logbook D6): the network's first
    /// archive if it is connected, else the hub.
    func archiveHost() -> IrohHost? {
        let hosts = directHosts()
        return network?.archive.lazy.compactMap { hosts[$0] }.first ?? hubHost
    }

    /// The network's machines other than the hub, by name.
    private var networkMachines: [NetMember] {
        (network?.members ?? [])
            .filter { $0.isMachine && $0.endpointId != hub?.irohEndpointId }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A script on a machine.
    func run(_ script: String, on machine: String) async throws -> (output: String, exitCode: Int) {
        let route = try route(machine)
        if let name = route.machine { return try await route.host.run(script, on: name) }
        return try await route.host.run(script)
    }

    /// Sends local files and folders to ~/etd-downloads on a machine. It
    /// shows on the session's terminal (`session`), or under the machine in
    /// the sidebar; `delivered` runs when it is done.
    @discardableResult
    func send(_ urls: [URL], to machine: String, session: String?,
              delivered: @escaping (SentFiles) -> Void = { _ in }) -> FileSend? {
        guard !urls.isEmpty else { return nil }
        let host: IrohHost
        do {
            let (routed, api) = try route(machine)
            guard api == nil else { throw HostError.other("\(machine) isn't in the etd network, so files can't go there. Run etd join on it first.") }
            host = routed
        } catch {
            flash("Can't send to \(machine): \(Self.describe(error))")
            return nil
        }
        let send = FileSend(machine: machine, session: session, names: urls.map(\.lastPathComponent))
        sends.append(send)
        log.add("Sending \(urls.count) item(s) to \(machine)\(session.map { "/" + $0 } ?? "")")
        let paths = urls.map(\.path)
        send.task = Task {
            // The machine reads the files during the send: keep access
            // to dropped files until it returns.
            let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { for url in scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let result = try await host.sendFiles(paths, session: session) { done, total in
                    Task { @MainActor in send.progress(done: done, total: total) }
                }
                guard !send.cancelled else { return }
                log.add("Sent to \(machine): \(result.paths.joined(separator: " "))\(result.typed ? " (typed by etd)" : "")")
                if session == nil {
                    send.paths = result.paths
                } else {
                    sends.removeAll { $0 === send }
                }
                delivered(result)
            } catch {
                guard !send.cancelled else { return }
                log.add("Send to \(machine) failed: \(error)")
                if session == nil {
                    send.error = Self.describe(error)
                } else {
                    sends.removeAll { $0 === send }
                    flash("Send failed: \(Self.describe(error))")
                }
            }
        }
        return send
    }

    /// Stops a send, or hides a finished one.
    func dismiss(_ send: FileSend) {
        if send.isRunning {
            send.cancelled = true
            send.task?.cancel()
            log.add("Send to \(send.machine) cancelled")
        }
        sends.removeAll { $0 === send }
    }

    func sends(to machine: String, session: String?) -> [FileSend] {
        sends.filter { $0.machine == machine && $0.session == session }
    }

    /// Files for the Send Files window (no duplicates).
    func queueSend(_ urls: [URL]) {
        for url in urls where !pendingSend.contains(url) { pendingSend.append(url) }
    }

    // MARK: - The etd network

    private func loadNetwork(_ hub: IrohHost) async {
        networkLoaded = Date()
        do {
            let info = try await hub.network()
            guard hubHost === hub else { return }
            if info != network {
                log.add("Network \(info.name): \(info.members.map(\.name).joined(separator: ", ")); archive: \(info.archive.joined(separator: ", "))")
                network = info
            }
        } catch {
            log.add("Network: \(error)")
        }
    }

    func reloadNetwork() async {
        guard let hubHost else { return }
        await loadNetwork(hubHost)
    }

    /// An `et://pair` link for a new device (or `etd join` for a machine).
    func invite(machine: Bool) async throws -> String {
        guard let hubHost else { throw HostError.unreachable("Not connected") }
        return try await hubHost.invite(machine: machine)
    }

    private func connectNetworkMachines() {
        guard let hub = hubHost else { return }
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
                defer { if self.hubHost === hub { self.mmConnecting.remove(name) } }
                do {
                    let (host, hostName) = try await self.connectMember(member, hub: hub)
                    guard self.hubHost === hub, self.networkMachines.contains(member) else {
                        await host.close()
                        return
                    }
                    self.log.add("Connected to \(name) (\(hostName)), \(host.pathLabel ?? "no path yet")")
                    self.mmHosts[name] = host
                    self.mmHostNames[name] = hostName
                    self.mmHostErrors[name] = nil
                    self.startEvents(host, machine: name)
                    for terminal in Array(self.terminals.values) + self.viewOnlyTerminals.values
                    where terminal.ref.machine == name && terminal.isVisible && !terminal.isAttached {
                        self.reattach(terminal)
                    }
                    self.tasks.append(Task { [weak self] in
                        let error = await host.waitClosed()
                        guard let self, self.mmHosts[name] === host else { return }
                        self.log.add("\(name): connection ended: \(error)")
                        self.dropMember(name)
                        self.mmHostErrors[name] = Self.describe(error)
                        self.scheduleRefresh(name)
                    })
                    self.scheduleRefresh(name)
                } catch {
                    guard self.hubHost === hub else { return }
                    self.log.add("\(name): \(error)")
                    self.mmHostErrors[name] = Self.describe(error)
                    // Its row says "Connecting…" until it is listed again.
                    self.scheduleRefresh(name)
                }
            }
        }
    }

    /// Right after this app pairs, a machine that hasn't heard of it yet
    /// refuses it as not paired: ask again (NewDeviceRetry, Board #105). The
    /// refusal can come with the first request, after a connect that worked.
    private func connectMember(_ member: NetMember, hub: IrohHost) async throws -> (IrohHost, String) {
        let first = Date()
        let pairedAgo = pairedAt.map { first.timeIntervalSince($0) }
        while true {
            do {
                let host = try await IrohLink.shared.connect(endpointId: member.endpointId, relayURL: member.relayUrls.first)
                return (host, try await host.hostName())
            } catch HostError.notPaired where hubHost === hub
                && NewDeviceRetry.askAgain(pairedAgo: pairedAgo, asking: Date().timeIntervalSince(first)) {
                log.add("\(member.name): not paired yet (this app is new to it); asking again")
                try await Task.sleep(for: .seconds(NewDeviceRetry.interval))
            }
        }
    }

    private func dropMember(_ name: String) {
        let host = mmHosts.removeValue(forKey: name)
        let feed = feeds.removeValue(forKey: name)
        mmHostNames[name] = nil
        Task {
            await feed?.close()
            await host?.close()
        }
    }

    // MARK: - Lists

    /// Every machine's sessions, in parallel: the hub, the network's
    /// machines by name, then machines the hub reaches by ssh.
    func refreshMachines() async {
        guard let host = hubHost, let hub = hubName else { return }
        if networkLoaded.map({ Date().timeIntervalSince($0) > 30 }) ?? true { await loadNetwork(host) }
        connectNetworkMachines()
        let networkNames = networkMachines.map(\.name)
        var names = [hub] + networkNames
        do {
            names += try await host.machines().filter { $0 != hub && $0 != hubHostName && !networkNames.contains($0) }
        } catch {
            log.add("machines: \(error)")
        }
        let routes = names.map { name in Result { try route(name) } }
        let connecting = Set(names.filter(isFirstConnect))
        let listed = await withTaskGroup(of: (Int, MmMachine).self) { group in
            for (i, name) in names.enumerated() {
                let route = routes[i]
                group.addTask {
                    do {
                        let (host, machine) = try route.get()
                        return (i, MmMachine(name: name, sessions: try await host.mmList(machine: machine)))
                    } catch {
                        return (i, Self.unlisted(name, error, connecting: connecting.contains(name)))
                    }
                }
            }
            var out: [(Int, MmMachine)] = []
            for await item in group { out.append(item) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        guard hubHost === host else { return }
        if listed != machines { machines = listed }
        updateBadge()
        if checkpointRead.map({ Date().timeIntervalSince($0) > 60 }) ?? true { await checkCheckpoint(host) }
    }

    // MARK: - Closed sessions: the hub's checkpoint (plans/007)

    /// Compares the hub's checkpoint with the running sessions, once a
    /// minute at most (each `mm` call starts an `mm agent`).
    private func checkCheckpoint(_ host: IrohHost) async {
        checkpointRead = Date()
        guard let hub = hubName, let output = try? await host.run("mm checkpoint show").output else { return }
        guard hubHost === host else { return }
        let running = ClosedSessionsState.running(machines.map { ($0.name, $0.sessions.map(\.name)) }, hub: hub)
        // A machine not answering lists no sessions; its own may still run.
        let unanswered = Set(machines.filter { $0.error != nil || $0.connecting }.map(\.name))
        if closedSessions.read(show: output, hub: hub, running: running, unanswered: unanswered) {
            log.add("Checkpoint: couldn't read `mm checkpoint show`")
        }
    }

    /// The Restore row's Hide: these stay closed.
    func hideMissing() {
        closedSessions.hide()
    }

    /// Starts the saved sessions that are not running (running ones are
    /// left alone), shows what it printed, and lists again.
    func restoreCheckpoint() {
        guard let host = hubHost, !mmRestoring else { return }
        mmRestoring = true
        Task {
            defer { mmRestoring = false }
            do {
                let (output, code) = try await host.run("mm checkpoint restore")
                log.add("Checkpoint restore (exit \(code)): \(output.suffix(300))")
                mmRestoreOutput = ClosedSessionsState.restoreText(output, exitCode: code)
            } catch {
                log.add("Checkpoint restore failed: \(error)")
                mmRestoreOutput = "Restore failed: \(Self.describe(error))"
            }
            checkpointRead = nil
            await refreshMachines()
        }
    }

    private func refreshMachine(_ name: String) async {
        guard let host = hubHost else { return }
        guard machines.contains(where: { $0.name == name }) else {
            await refreshMachines()
            return
        }
        let listed: MmMachine
        do {
            let (target, machine) = try route(name)
            listed = MmMachine(name: name, sessions: try await target.mmList(machine: machine))
        } catch {
            listed = Self.unlisted(name, error, connecting: isFirstConnect(name))
        }
        guard hubHost === host, let i = machines.firstIndex(where: { $0.name == name }) else { return }
        if machines[i] != listed { machines[i] = listed }
        updateBadge()
    }

    /// A machine that couldn't be listed: "Connecting…" while its own
    /// connection is being made (no error yet), else why.
    nonisolated private static func unlisted(_ name: String, _ error: any Error, connecting: Bool) -> MmMachine {
        MmMachine(name: name, sessions: [], error: connecting ? nil : describe(error), connecting: connecting)
    }

    /// Events come in bursts (title changes); one list a second is enough.
    func scheduleRefresh(_ machine: String? = nil) {
        if let machine { refreshNames.insert(machine) } else { refreshAll = true }
        guard refreshTask == nil else { return }
        refreshTask = Task {
            try? await Task.sleep(for: .seconds(1))
            refreshTask = nil
            let all = refreshAll, names = refreshNames
            refreshAll = false
            refreshNames = []
            guard !Task.isCancelled else { return }
            if all {
                await refreshMachines()
            } else {
                for name in names.sorted() { await refreshMachine(name) }
            }
        }
    }

    func info(for ref: SessionRef) -> MmSessionInfo? {
        machines.first { $0.name == ref.machine }?.sessions.first { $0.name == ref.name }
    }

    /// Sessions with a bell nobody has seen.
    var bellCount: Int {
        machines.reduce(0) { $0 + $1.sessions.filter { $0.bells > 0 }.count }
    }

    private func updateBadge() {
        let count = bellCount
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
    }

    // MARK: - Events

    private func startEvents(_ host: IrohHost, machine: String) {
        let hub = hubHost
        let alive = { [weak self] in
            guard let self, self.hubHost === hub, hub != nil else { return false }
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
                    self.feeds[machine] = feed
                    while true {
                        var event = try await feed.next()
                        if host === hub {
                            // The hub's own events, and those of machines it reaches by ssh.
                            if event.machine == self.hubHostName { event.machine = machine }
                            if self.networkMachines.contains(where: { $0.name == event.machine })
                                || self.mmHostNames.values.contains(event.machine) { continue }
                        } else {
                            guard event.machine == self.mmHostNames[machine] || event.machine == machine else { continue }
                            event.machine = machine
                        }
                        self.handle(event)
                    }
                } catch {
                    guard alive() else { return }
                    self.log.add("events (\(machine)): \(error)")
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        })
    }

    private func handle(_ event: MmEventInfo) {
        switch event.kind {
        case .bell, .notify:
            let ref = SessionRef(machine: event.machine, name: event.session)
            if let terminal = terminals[ref], terminal.isVisible, NSApp.isActive { break }
            notify(ref, title: event.title)
            scheduleRefresh(event.machine)
        case .titleChanged, .exited, .started:
            scheduleRefresh(event.machine)
        }
    }

    /// A bell in a session you aren't looking at: a notification while E.T.
    /// is in the background, a notice while it's in front.
    private func notify(_ ref: SessionRef, title: String) {
        if NSApp.isActive {
            flash("\(feed.row(machine: ref.machine, name: ref.name)?.displayTitle ?? ref.id) needs you")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = feed.row(machine: ref.machine, name: ref.name)?.displayTitle ?? ref.id
        content.body = title.isEmpty ? "Needs you" : title
        content.userInfo = ["machine": ref.machine, "session": ref.name]
        content.sound = .default
        let request = UNNotificationRequest(identifier: ref.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func flash(_ text: String) {
        notice = text
        Task {
            try? await Task.sleep(for: .seconds(4))
            if notice == text { notice = nil }
        }
    }

    // MARK: - The list (docs/PLAN-focus.md §3.1)

    private var isOnScreen: Bool {
        #if DEBUG
        if DebugHooks.offscreenWindow != nil { return true }
        #endif
        return NSApp.occlusionState.contains(.visible)
    }

    func rerank() {
        if ranked { feed.update(machines) }
    }

    func newsInSession() async {
        await feed.refresh()
        rerank()
    }

    /// The session leaves the screen: what it said so far is read.
    func left(_ ref: SessionRef) {
        feed.markOpened(machine: ref.machine, name: ref.name)
        rerank()
    }

    /// In the front window.
    func show(machine: String, name: String) { requestedRef = SessionRef(machine: machine, name: name) }

    /// In the Logbook window.
    func openTranscript(_ key: LogbookKey, of name: String) {
        logbook.open(key)
        AppDelegate.openWindow?(id: "logbook")
    }

    /// Who else has it open: not this app.
    func others(_ row: AgentFeed.Row) -> Int {
        max(0, row.attached - (terminals[SessionRef(row)]?.isAttached == true ? 1 : 0))
    }

    /// Names that dictation should know.
    var spokenNames: [String] {
        Array(Set(["claude", "tmux", "git", "ssh"] + projects.projects.map(\.name) + machines.flatMap { [$0.name] + $0.sessions.map(\.name) }))
    }

    // MARK: - Terminals

    /// The terminal for a session, attached. Older terminals beyond
    /// `keepAttached` detach (they attach again when shown).
    func terminal(for ref: SessionRef) -> SessionTerminal {
        let terminal = terminals[ref] ?? {
            let new = SessionTerminal(ref: ref, fleet: self)
            terminals[ref] = new
            return new
        }()
        recent.removeAll { $0 == ref }
        recent.append(ref)
        // One on the screen stays, also when it is the oldest.
        while recent.count > Self.keepAttached, let i = recent.firstIndex(where: { $0 != ref && terminals[$0]?.isVisible != true }) {
            terminals[recent.remove(at: i)]?.detach()
        }
        if !terminal.isAttached, phase == .ready { reattach(terminal) }
        return terminal
    }

    /// A view-only window's terminal: its own, attached read-only, so the
    /// window never writes to the session (plans/007).
    func viewOnlyTerminal(for ref: SessionRef) -> SessionTerminal {
        let terminal = viewOnlyTerminals[ref] ?? {
            let new = SessionTerminal(ref: ref, fleet: self, readOnly: true)
            viewOnlyTerminals[ref] = new
            return new
        }()
        if !terminal.isAttached, phase == .ready { reattach(terminal) }
        return terminal
    }

    /// The last view-only window of the session closed.
    func closeViewOnly(_ ref: SessionRef) {
        guard let terminal = viewOnlyTerminals[ref], !terminal.isVisible else { return }
        terminal.detach()
        viewOnlyTerminals[ref] = nil
    }

    // MARK: - Attached only while in use

    /// Seconds since the last keyboard, mouse or trackpad input on this Mac.
    static var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// etd sends no push for a session with a client attached, so the app
    /// holds sessions only while you can see them. In front: the newest
    /// `keepAttached`. In the background: the visible ones, until the Mac
    /// is idle 2 minutes (or locked or asleep). Then none: the screen stays
    /// as it was, and the session attaches again when you come back.
    private func holdOnlyWhileUsed() {
        guard phase == .ready else { return }
        #if DEBUG
        // Headless snapshots are never the front app.
        if DebugHooks.offscreenWindow != nil { return }
        #endif
        let active = NSApp.isActive
        let used = Self.idleSeconds < 120
        for terminal in recent.compactMap({ terminals[$0] }) + viewOnlyTerminals.values {
            let ref = terminal.ref
            let hold = used && (active || terminal.isVisible)
            if hold, !terminal.isAttached, terminal.status == .detached {
                reattach(terminal)
            } else if !hold, terminal.isAttached {
                log.add("Detaching \(ref.id): \(active ? "idle" : "E.T. in the background")")
                terminal.detach()
            }
        }
    }

    func reattach(_ terminal: SessionTerminal) {
        // A managed session has no manymux session: attaching to its name
        // could make one (plans/012).
        guard !Live.isManaged(terminal.ref.name) else { return }
        do {
            let (host, machine) = try route(terminal.ref.machine)
            terminal.attach(host: host, machine: machine)
        } catch {
            terminal.failed(Self.describe(error))
        }
    }

    /// The session ended: drop its terminal and list its machine again.
    func ended(_ ref: SessionRef) {
        terminals[ref] = nil
        viewOnlyTerminals[ref] = nil
        recent.removeAll { $0 == ref }
        scheduleRefresh(ref.machine)
    }

    func renamed(_ ref: SessionRef, to name: String) {
        reader.renamed(ref.name, to: name, on: ref.machine)
        var new = ref
        new.name = name
        if let viewOnly = viewOnlyTerminals.removeValue(forKey: ref) {
            viewOnly.renamed(to: name)
            viewOnlyTerminals[new] = viewOnly
        }
        guard let terminal = terminals.removeValue(forKey: ref) else { return }
        terminal.renamed(to: name)
        terminals[new] = terminal
        recent = recent.map { $0 == ref ? new : $0 }
        scheduleRefresh(ref.machine)
    }

    // MARK: - Spawn, rename, end

    func start(on machine: String, folder: String?, command: [String], name: String?) async throws -> String {
        do {
            let (host, api) = try route(machine)
            // Any size: the window gives it its own.
            let got = try await host.mmSpawn(machine: api, name: name, command: command, folder: folder, cols: 120, rows: 40)
            // Without the words for an agent: the log can be shared.
            log.add("Spawned \(machine)/\(got): \(command.first ?? "shell")\(folder.map { " in \($0)" } ?? "")")
            await refreshMachine(machine)
            return got
        } catch {
            log.add("Spawn on \(machine) failed: \(error)")
            throw error
        }
    }

    func rename(_ ref: SessionRef, to newName: String) {
        let newName = Manymux.sessionName(newName)
        guard !newName.isEmpty, newName != ref.name, !Live.isManaged(ref.name) else { return }
        if let terminal = terminals[ref], terminal.isAttached {
            terminal.rename(to: newName)
            return
        }
        Task {
            do {
                let (host, api) = try route(ref.machine)
                try await host.mmRename(machine: api, name: ref.name, to: newName)
                renamed(ref, to: newName)
            } catch {
                flash("Rename failed: \(Self.describe(error))")
            }
            await refreshMachine(ref.machine)
        }
    }

    func end(_ ref: SessionRef) {
        // A managed session is no manymux session (plans/012).
        guard !Live.isManaged(ref.name) else { return closeManaged(machine: ref.machine, name: ref.name) }
        Task {
            do {
                let (host, api) = try route(ref.machine)
                try await host.mmKill(machine: api, name: ref.name)
                log.add("Ended \(ref.id)")
                closedSessions.ended(ref.name, on: ref.machine, hub: hubName ?? "")
            } catch {
                flash("Couldn't end \(ref.name): \(Self.describe(error))")
            }
            await refreshMachine(ref.machine)
        }
    }

    // MARK: - Copilot (plans/007)

    var copilotPages: [SessionRef] { feed.rows.map(SessionRef.init) }

    func copilotTitle(for ref: SessionRef) -> String {
        Nicknames.shared.session(machine: ref.machine, name: ref.name)
    }

    func copilotSource(for ref: SessionRef) -> String {
        guard let key = feed.row(machine: ref.machine, name: ref.name)?.transcript else { return ref.id }
        return key.id + "#" + (logbook.branch(key) ?? "")
    }

    func transcript(for ref: SessionRef) async throws -> (host: String, turns: [Transcript.Turn]) {
        // Opened before the Logbook answered: ask it once.
        if feed.row(machine: ref.machine, name: ref.name)?.transcript == nil { await newsInSession() }
        guard let key = feed.row(machine: ref.machine, name: ref.name)?.transcript else {
            throw SummaryError.failed("The Logbook has no transcript for this session (or it is set to Do not record)")
        }
        return (ref.machine, try await logbookTurns(key))
    }

    func copilotAgent(for ref: SessionRef) -> AgentProfile? {
        feed.row(machine: ref.machine, name: ref.name)?.profile
    }

    func agentName(for ref: SessionRef) -> String {
        copilotAgent(for: ref)?.shortName ?? "Agent"
    }

    /// As on the iPhone: the box keeps its text until the session has it; a
    /// write that broke off goes again without Return.
    func send(_ box: ComposeBox, to ref: SessionRef, again: Bool, sent: @escaping (_ message: String, _ entered: Bool) -> Void) {
        let unsure = again && box.field.unsent?.unsure == true
        guard let message = again ? box.field.beginAgain()?.text : box.field.begin() else { return }
        let enter = box.pressEnter && !unsure
        let terminal = terminal(for: ref)
        Task {
            let result = await terminal.type(message, pressEnter: enter)
            box.field.end(result)
            if result == .sent { return sent(message, enter) }
            // Closed meanwhile: the session's own field has it from now on.
            if !box.isOpen, let unsent = box.field.unsent {
                reader.lose(unsent, of: ref, title: copilotTitle(for: ref))
            }
        }
    }

    func canSendAgain(_ message: MessageField.Unsent, to ref: SessionRef) -> Bool {
        !message.unsure || !message.text.contains("\n") || terminal(for: ref).view.getTerminal().bracketedPasteMode
    }

    nonisolated static func describe(_ error: any Error) -> String {
        switch error {
        case HostError.other(let detail), HostError.closed(let detail), HostError.unreachable(let detail): detail
        case HostError.notPaired: "This Mac isn't paired with that machine (or it was revoked). Pair again with a new `etd invite` link."
        default: "\(error)"
        }
    }
}

/// A ring buffer of log lines (Help → Debug Log).
@MainActor @Observable
final class DebugLog {
    private(set) var lines: [String] = []
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// Also written to ~/Library/Logs/et-mac.log.
    @ObservationIgnored private let fileURL: URL? = {
        guard let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Logs") else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("et-mac.log")
    }()
    @ObservationIgnored private lazy var file: FileHandle? = {
        guard let fileURL else { return nil }
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: fileURL)
        _ = try? handle?.seekToEnd()
        return handle
    }()

    func add(_ line: String) {
        let stamped = "\(formatter.string(from: Date())) \(line)"
        lines.append(stamped)
        if lines.count > 3000 { lines.removeFirst(lines.count - 3000) }
        try? file?.write(contentsOf: Data((stamped + "\n").utf8))
    }

    var text: String { lines.joined(separator: "\n") }
}

/// One `sendFiles` call: its progress, then its paths or error.
@MainActor @Observable
final class FileSend: Identifiable {
    let machine: String
    let session: String?
    let names: [String]
    private(set) var done: UInt64 = 0
    private(set) var total: UInt64 = 0
    /// Where the items landed (machine sends; session sends type them).
    var paths: [String]?
    var error: String?
    @ObservationIgnored var cancelled = false
    @ObservationIgnored var task: Task<Void, Never>?

    init(machine: String, session: String?, names: [String]) {
        self.machine = machine
        self.session = session
        self.names = names
    }

    var isRunning: Bool { paths == nil && error == nil }

    var label: String { names.count == 1 ? names[0] : "\(names.count) items" }

    /// 0…1, nil before the size is known.
    var fraction: Double? { total == 0 ? nil : Double(done) / Double(total) }

    /// `done` comes from the machine and starts from 0 again on a resend.
    func progress(done: UInt64, total: UInt64) {
        guard isRunning else { return }
        self.done = done
        self.total = total
    }
}
