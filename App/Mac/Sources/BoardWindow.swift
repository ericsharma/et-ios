import AppKit
import SwiftUI

/// The Board window on the Mac (⌘⇧B, PLAN-board): opening a session brings
/// a main window forward with it, as the Logbook does.
struct BoardScene: View {
    @Environment(Fleet.self) private var fleet
    @Environment(Agents.self) private var agents
    @Environment(\.openWindow) private var openWindow
    @State private var board: BoardModel?

    var body: some View {
        Group {
            if let board {
                BoardView(board: board, agents: agents, machines: { fleet.machines.map(\.name) }) { machine, name, fresh in
                    Task {
                        if fresh { await fleet.refreshMachines() }
                        show(SessionRef(machine: machine, name: name))
                    }
                }
            } else {
                ProgressView()
            }
        }
        .frame(minWidth: 520, minHeight: 420)
        .onAppear {
            if board == nil {
                board = BoardModel(host: { fleet.archiveHost() }, log: { fleet.log.add($0) })
            }
        }
    }

    private func show(_ ref: SessionRef) {
        showInMainWindow(ref, fleet: fleet, openWindow: openWindow)
    }
}

/// The sidebar's Board row (PLAN-ui-cleanup M1, U8): how many tasks wait
/// on the owner, else how many agents run, and the fullest 5-hour limit.
/// A click opens the Board window.
struct BoardRow: View {
    @Environment(Fleet.self) private var fleet
    @Environment(Agents.self) private var agents
    @Environment(\.openWindow) private var openWindow
    /// Open tasks for you at the last read; nil: not read yet.
    @State private var forYou: Int?

    var body: some View {
        PlaceRow(title: "Board", systemImage: "checklist", caption: caption, alert: (forYou ?? 0) > 0) {
            openWindow(id: "board")
        } trailing: {
            if let fullest { UsageMeter(limit: fullest, compact: true) }
        }
        .help("Tasks for you, agents and their usage, messages (⌘⇧B)")
        // The overview alone, once a minute: the Board window reads the rest.
        .task(id: fleet.phase) {
            guard fleet.phase == .ready else { return }
            while !Task.isCancelled {
                if let overview = try? await fleet.archiveHost()?.board(.overview) {
                    // A change waiting for Confirm counts as for you.
                    forYou = (overview.forYou?.count ?? 0) + (overview.confirms?.count ?? 0)
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private var caption: String {
        switch forYou {
        case nil: "Tasks, agents, usage"
        case 0: agents.running.isEmpty ? "Nothing waits on you" : "\(agents.running.count) running"
        case let n?: "\(n) for you"
        }
    }

    /// The most used 5-hour limit of all logins.
    private var fullest: Agents.Limit? {
        agents.accounts.compactMap { $0.limits.first(where: \.isFiveHour) }.max { $0.percent < $1.percent }
    }
}
