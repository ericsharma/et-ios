import ETCore
import Foundation
import Network
import Observation
import SwiftUI

/// A file opened in E.T. from AirDrop, Files or the share sheet, waiting
/// for the user to pick a window.
struct IncomingFile: Identifiable {
    let id = UUID()
    let name: String
    /// Our own copy (SessionController.stage), deleted after the send.
    let url: URL
}

/// An `et://pair` link waiting for the user to confirm it.
struct PendingPairing: Identifiable {
    let id = UUID()
    let url: String
    let ticket: PairingTicket
}

/// App-wide state: saved servers, the client key, and the live session.
@MainActor @Observable
final class AppModel {
    private(set) var servers: [ServerConfig] = []
    let log = DebugLog()
    private(set) var session: SessionController?
    /// A file opened in E.T., until it's sent to a window.
    var incomingFile: IncomingFile?
    /// A pairing link the confirm sheet shows.
    var pendingPairing: PendingPairing?
    /// Set while pairing runs, or to the error when it failed.
    private(set) var pairingStatus: String?
    private(set) var isPairing = false
    /// A tapped Board push: the session screen opens the Board.
    var boardRequested = false
    /// The server to reconnect to when the app comes back to the foreground.
    private var activeServerID: UUID?
    private let pathMonitor = NWPathMonitor()
    private var lastPath: String?
    /// Answers from the Lock Screen that run now (Board #182).
    private var pushAnswers = PushAnswers()

    private static let supportDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private let storeURL = AppModel.supportDir.appendingPathComponent("servers.json")

    init() {
        if let data = try? Data(contentsOf: storeURL),
           let saved = try? JSONDecoder().decode([ServerConfig].self, from: data) {
            // SSH servers from an older E.T. are gone.
            servers = saved.filter(\.isIroh)
        }
        startPathMonitor()
        // One endpoint for all iroh servers; it takes seconds, so start it now.
        IrohLink.shared.start { [log] line in Task { @MainActor in log.add(line) } }
        // SPEC §7: on launch, the server used last. It connects when the app
        // comes on the screen (`scenePhaseChanged`) or something needs it: iOS
        // also starts the app for a push or the widget, with nobody there.
        if session == nil, let id = UserDefaults.standard.string(forKey: "lastServerID").flatMap(UUID.init(uuidString:)),
           let server = servers.first(where: { $0.id == id }) {
            use(server)
        }
        for line in Push.traceLines.suffix(8) { log.add("push trace: \(line)") }
        WidgetRefresh.shared.source = { [weak self] in self?.session.map { ($0.server, $0.feed) } }
        WidgetRefresh.shared.log = { [log] in log.add($0) }
        Push.shared.onBoardAction = { [weak self] action in self?.boardAction(action) }
        Push.shared.onAnswer = { [weak self] answer in self?.answer(answer) }
        // The Live Activity push-to-start token goes to the hub on each
        // attach, and again when it changes (PLAN-board §6.1).
        LiveActivities.shared.onChange = { [weak self] token in
            self?.log.add(token.map { "Live Activities: token \($0.prefix(8))…" } ?? "Live Activities: no token")
            self?.session?.activityTokenChanged()
        }
        LiveActivities.shared.start()
        // Last: a tap that launched the app is delivered now, with the key
        // loaded and the session (if any) already starting.
        Push.shared.onOpen = { [weak self] request in self?.open(request) }
    }

    /// A file opened in E.T. ("Open in…"): kept until the user picks a
    /// window for it.
    func receive(_ url: URL) {
        if url == HomeSnapshot.board || url == HomeSnapshot.home {
            log.add("Widget: open \(url.host() ?? "")")
            if let session, session.isDisconnected { session.reconnect() }
            if url == HomeSnapshot.board { boardRequested = true } else { session?.showHome() }
            return
        }
        // A row of the widget or a Live Activity: the agent's session (opened
        // like a push's).
        if let target = BoardAgentAttributes.session(from: url) {
            log.add("Widget: open \(target.machine)/\(target.session)")
            open(Push.OpenRequest(manymux: Push.ManymuxTarget(machine: target.machine, session: target.session)))
            return
        }
        if url.scheme == "et" {
            receivePairingLink(url.absoluteString)
            return
        }
        guard url.isFileURL else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            // A copy on disk, not in memory: the file can be large.
            let copy = try SessionController.stage(copyOf: url)
            incomingFile = IncomingFile(name: url.lastPathComponent, url: copy)
            log.add("Opened file \(url.lastPathComponent)")
            // iOS copied it into our Inbox; the send uses its own copy.
            if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        } catch {
            log.add("Couldn't read opened file: \(error)")
        }
    }

    /// A tapped notification: connect to its server if needed, then open
    /// its session or the Board.
    private func open(_ request: Push.OpenRequest) {
        guard let server = servers.first(where: { $0.id == request.server })
                ?? session?.server ?? servers.first else { return }
        if request.board {
            log.add("Notification: Board")
            if let session, session.server.id == server.id {
                if session.isDisconnected { session.reconnect() }
            } else {
                connect(server)
            }
            boardRequested = true
            return
        }
        if let target = request.manymux {
            log.add("Notification: manymux \(target.machine)/\(target.session)")
            Push.shared.pendingManymux = target
            if let session, session.server.id == server.id {
                if session.isDisconnected { session.reconnect() }
                session.openPendingWindow()
            } else {
                connect(server)
            }
            return
        }
        log.add("Notification: no session named")
        if let session, session.server.id == server.id {
            if session.isDisconnected { session.reconnect() }
        } else {
            connect(server)
        }
    }

    // MARK: - Pairing (etd)

    /// An `et://pair?t=…` link, from the Camera app or pasted: shows the
    /// confirm sheet.
    func receivePairingLink(_ text: String) {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let ticket = try IrohLink.ticket(from: link)
            log.add("Pairing link for \(ticket.hostName) (\(ticket.endpointId.prefix(8)))")
            pairingStatus = nil
            pendingPairing = PendingPairing(url: link, ticket: ticket)
        } catch {
            log.add("Bad pairing link: \(error)")
            pairingStatus = "That isn't a valid pairing link. Run `etd pair` on the machine for a new one.\n\n(\(error))"
            pendingPairing = nil
        }
    }

    /// Pairs, adds (or updates) the server, and connects to it.
    func confirmPairing() {
        guard let pending = pendingPairing, !isPairing else { return }
        isPairing = true
        pairingStatus = "Pairing with \(pending.ticket.hostName)…"
        let deviceName = UIDevice.current.name
        Task {
            defer { isPairing = false }
            do {
                let paired = try await IrohLink.shared.pair(url: pending.url, deviceName: deviceName)
                log.add("Paired with \(paired.hostName) (\(paired.endpointId.prefix(8)))")
                var server = servers.first { $0.irohEndpointId == paired.endpointId }
                    ?? ServerConfig(name: paired.hostName, host: paired.hostName)
                server.host = paired.hostName
                server.irohEndpointId = paired.endpointId
                server.irohRelayURL = paired.relayURL
                save(server)
                pendingPairing = nil
                pairingStatus = nil
                connect(server, pairedAt: Date())
            } catch {
                log.add("Pairing failed: \(error)")
                pairingStatus = "Pairing failed: \(SessionController.describe(error, server: ServerConfig(host: pending.ticket.hostName)))"
            }
        }
    }

    func cancelPairing() {
        pendingPairing = nil
        pairingStatus = nil
    }

    // MARK: - Servers

    func save(_ server: ServerConfig) {
        if let i = servers.firstIndex(where: { $0.id == server.id }) {
            servers[i] = server
        } else {
            servers.append(server)
        }
        persist()
    }

    func delete(_ server: ServerConfig) {
        servers.removeAll { $0.id == server.id }
        persist()
    }

    private func persist() {
        do {
            try JSONEncoder().encode(servers).write(to: storeURL, options: .atomic)
        } catch {
            log.add("Could not save servers: \(error)")
        }
    }

    // MARK: - Network

    /// SPEC §7: reconnect when the network path changes (Wi-Fi ↔ cellular).
    private func startPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let description = path.status == .satisfied
                ? path.availableInterfaces.map { "\($0.type)" }.joined(separator: ",") : "offline"
            Task { @MainActor in self?.pathChanged(to: description, satisfied: path.status == .satisfied) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "et.path"))
    }

    private func pathChanged(to description: String, satisfied: Bool) {
        defer { lastPath = description }
        guard let previous = lastPath, previous != description else { return }
        log.add("Network: \(previous) → \(description)")
        guard satisfied, let session, UIApplication.shared.applicationState == .active else { return }
        // iroh moves a connection to the new path itself (Wi-Fi ↔ cellular,
        // relay ↔ direct); closing it would break every open stream (the
        // Browser's pages, attachments).
        if session.isDisconnected || session.isReconnecting { session.reconnect() }
    }

    // MARK: - Session

    /// `pairedAt`: when this device just paired with it (NewDeviceRetry).
    func connect(_ server: ServerConfig, pairedAt: Date? = nil) {
        session?.disconnect()
        UserDefaults.standard.set(server.id.uuidString, forKey: "lastServerID")
        use(server, pairedAt: pairedAt)
        session?.reconnect()
    }

    /// Its session, not connected yet.
    private func use(_ server: ServerConfig, pairedAt: Date? = nil) {
        activeServerID = server.id
        session = SessionController(server: server, log: log, pairedAt: pairedAt)
    }

    /// Leaves the terminal and goes back to the server list.
    func closeSession() {
        session?.disconnect()
        session = nil
        activeServerID = nil
        UserDefaults.standard.removeObject(forKey: "lastServerID")
    }

    /// For an answer to a push: the Board's machine, connecting first if the
    /// app closed its connection; nil after 20 s.
    private func boardHost() async -> IrohHost? {
        guard let session else { return nil }
        if session.isDisconnected { session.reconnect() }
        for _ in 0..<40 {
            if session.state == .connected, let host = session.archiveHost() { return host }
            try? await Task.sleep(for: .milliseconds(500))
        }
        log.add("The Board's machine: not connected after 20 s")
        return nil
    }

    /// Accept / Revise from a review push, Confirm / Deny from a confirm
    /// push: connects if needed, sends the op, and lets go again if the app
    /// is still in the background. A failure (e.g. a confirm that expired
    /// or was answered on the Board) comes back as a notification.
    private func boardAction(_ action: Push.BoardAction) {
        answerPush("board action") { [self] in
            do {
                guard let host = await boardHost() else { throw HostError.other("Not connected to the Board's machine") }
                let reply = try await host.board(action.op)
                log.add("Board action \(action.what): \(reply.reply)")
            } catch {
                log.add("Board action \(action.what) failed: \(error)")
                Push.shared.actionFailed(action, (error as? LocalizedError)?.errorDescription ?? String(describing: error))
            }
        }
    }

    /// Yes or Reply on an agent's push (docs/PLAN-focus.md §3.4): connects to
    /// its machine if needed and types the answer, if the agent still waits
    /// at that question. Anything else comes back as a notification.
    private func answer(_ answer: Push.Answer) {
        answerPush("answer") { [self] in
            guard let session else {
                Push.shared.answerFailed(answer, "Not paired with a machine")
                return
            }
            if session.isDisconnected { session.reconnect() }
            // iOS gives about 30 s.
            switch await session.answer(machine: answer.target.machine, name: answer.target.session, askID: answer.askID,
                                        text: answer.text, wait: 20) {
            case .sent: session.feed.settled(answer.askID)
            case .movedOn:
                session.feed.settled(answer.askID)
                Push.shared.answerFailed(answer, "It has moved on from that question. Nothing was typed.")
            case .failed(let why): Push.shared.answerFailed(answer, why)
            }
        }
    }

    /// Runs an answer from the Lock Screen in iOS's background time. Two can
    /// run at once on the one connection: only the last to end lets it go
    /// (Board #182).
    private func answerPush(_ name: String, _ work: @escaping @MainActor () async -> Void) {
        let background = UIApplication.shared.beginBackgroundTask(withName: name)
        pushAnswers.begin()
        Task {
            defer { UIApplication.shared.endBackgroundTask(background) }
            await work()
            await pushAnswered(last: pushAnswers.end())
        }
    }

    /// Home shows what has changed; with the app closed, the widget, and the
    /// connection goes again after the last answer, as `.background` leaves it.
    private func pushAnswered(last: Bool) async {
        guard let session else { return }
        guard UIApplication.shared.applicationState == .background else { return await session.news() }
        guard last else { return }
        session.disconnect(seen: false)
        WidgetRefresh.shared.left()
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            // The app is still in front: this reload of the widget does not
            // count for iOS's daily limit.
            session?.leavesScreen()
        case .background:
            // SPEC §7: close the connection; the sessions keep running.
            session?.disconnect()
            WidgetRefresh.shared.left()
        case .active:
            if let session, session.isDisconnected, activeServerID != nil {
                log.add("Foreground: connecting")
                session.reconnect()
            } else if let session {
                // Kept connected in the background: lists may be stale.
                session.cameToScreen()
                Task {
                    await session.refreshMachines()
                    await session.newsInSession()
                }
            }
        default:
            break
        }
    }
}

/// A ring buffer of log lines the user can share from the app.
@MainActor @Observable
final class DebugLog {
    private(set) var lines: [String] = []
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    func add(_ line: String) {
        lines.append("\(formatter.string(from: Date())) \(line)")
        if lines.count > 3000 { lines.removeFirst(lines.count - 3000) }
    }

    var text: String { lines.joined(separator: "\n") }
}
