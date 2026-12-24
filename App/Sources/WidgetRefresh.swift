import BackgroundTasks
import ETCore
import UIKit

/// Keeps the widget fresh with the app closed (docs/PLAN-focus.md P5): when the
/// owner leaves the app, when a push wakes it (`content-available`, from
/// et-notify), and now and then (20 min at the earliest; iOS picks when).
///
/// It has a connection of its own, to the hub only, and closes it again. With
/// `SessionController`'s, every machine would hear that E.T. is open and keep
/// its next push to itself.
@MainActor
final class WidgetRefresh {
    static let shared = WidgetRefresh()
    static let taskID = "xyz.ericsharma.et.board-refresh"

    /// Set by AppModel: the server used last, and Home's list.
    var source: (() -> (server: ServerConfig, feed: AgentFeed)?)?
    var log: @MainActor @Sendable (String) -> Void = { _ in }
    private var last: (work: Task<Bool, Never>, began: Date)?
    /// The list of the last refresh, until the owner has been in the app.
    private var known: AgentFeed?

    /// Before the end of launch (AppDelegate).
    func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskID, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                WidgetRefresh.shared.schedule()
                WidgetRefresh.shared.refresh { task.setTaskCompleted(success: $0) }
            }
        }
    }

    private func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: Self.taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 20 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// The app has closed its connection, and nobody looks at Home any more:
    /// the owner has left, or has answered a push without opening the app.
    func left() {
        schedule()
        known = nil
        let time = UIApplication.shared.beginBackgroundTask(withName: "widget")
        refresh { _ in UIApplication.shared.endBackgroundTask(time) }
    }

    /// Asks for the news. `question`: the one a push shows; the archive can
    /// hear of it a few seconds later. `done` comes in time for iOS, which
    /// gives 30 s.
    func refresh(question: String? = nil, done: @escaping (Bool) -> Void) {
        // One after the other: a push that comes during a refresh can bring
        // something that this one has missed. An old one does not count: iOS
        // froze the app in the middle of it.
        let before = last.flatMap { Date().timeIntervalSince($0.began) < 20 ? $0.work : nil }
        let work = Task {
            _ = await before?.value
            return await ask(question)
        }
        last = (work, .now)
        var open = true
        func end(_ fresh: Bool) {
            if open { done(fresh) }
            open = false
        }
        Task { end(await work.value) }
        Task {
            try? await Task.sleep(for: .seconds(25))
            end(false)
        }
    }

    private func ask(_ question: String?) async -> Bool {
        guard let (server, home) = source?(), let id = server.irohEndpointId else { return false }
        let began = Date()
        var open: [IrohHost] = []
        var fresh = false
        do {
            let hub = try await IrohLink.shared.connect(endpointId: id, relayURL: server.irohRelayURL)
            open.append(hub)
            let network = try? await hub.network()
            let host = try await hub.hostName()
            let name = network?.members.first { $0.endpointId == id }?.name ?? host
            // The archive is the hub, or another machine of the network.
            var archive = hub
            if let other = network?.archive.first, other != name, let member = network?.members.first(where: { $0.name == other }),
               let host = try? await IrohLink.shared.connect(endpointId: member.endpointId, relayURL: member.relayUrls.first) {
                archive = host
                open.append(host)
            }
            let feed = AgentFeed(after: known ?? home, archive: { archive }, log: log)
            async let news = feed.refresh()
            // The hub's node follows the sessions of every machine.
            let machines = await sessions(hub, name, host)
            guard !machines.isEmpty else { throw HostError.other("no machine has answered") }
            fresh = await news
            feed.update(machines)
            for _ in 0..<3 {
                guard let question, !feed.rows.contains(where: { $0.ask?.id == question }) else { break }
                try? await Task.sleep(for: .seconds(2))
                fresh = await feed.refresh()
                feed.update(machines)
            }
            known = feed
            feed.publish()
            log(String(format: "Widget: %@ (%.1f s)", fresh ? feed.headline : "no news", Date().timeIntervalSince(began)))
        } catch {
            log("Widget: \(error)")
        }
        for host in open { await host.close() }
        return fresh
    }

    /// Every machine's sessions. One that is asleep does not answer: after 5 s
    /// it is left out, as on Home. `name`: the hub's in the network.
    private func sessions(_ hub: IrohHost, _ name: String, _ host: String) async -> [MmMachine] {
        let names = [name] + ((try? await hub.machines()) ?? []).filter { $0 != name && $0 != host }
        var listed: [String: MmMachine] = [:]
        var waiting = Set(names)
        for machine in names {
            Task {
                let sessions = try? await hub.mmList(machine: machine == name ? nil : machine)
                if let sessions { listed[machine] = MmMachine(name: machine, sessions: sessions) }
                waiting.remove(machine)
            }
        }
        let began = Date()
        while !waiting.isEmpty, Date().timeIntervalSince(began) < 5 { try? await Task.sleep(for: .milliseconds(50)) }
        return names.compactMap { listed[$0] }
    }
}
