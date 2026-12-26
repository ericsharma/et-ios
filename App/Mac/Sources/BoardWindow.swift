import AppKit
import ETCore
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
                BoardView(board: board, agents: agents, machines: { fleet.machines.map(\.name) }, openSession: { machine, name, fresh in
                    Task {
                        if fresh { await fleet.refreshMachines() }
                        show(SessionRef(machine: machine, name: name))
                    }
                }, openLogbook: { machine, name in
                    showRoute(.logbook(machine: machine, session: name), fleet: fleet, openWindow: openWindow)
                }, opening: Binding(get: { fleet.boardRequest }, set: { fleet.boardRequest = $0 }))
            } else {
                ProgressView()
            }
        }
        .frame(minWidth: 520, minHeight: 420)
        .onAppear {
            if board == nil {
                // Each overview it reads is the sidebar's too.
                board = BoardModel(host: { fleet.archiveHost() }, log: { fleet.log.add($0) }, onOverview: {
                    fleet.feed.take($0)
                    fleet.rerank()
                })
            }
        }
    }

    private func show(_ ref: SessionRef) {
        showInMainWindow(ref, fleet: fleet, openWindow: openWindow)
    }
}

/// The sidebar's Board row (PLAN-ui-cleanup M1, U8): how many tasks wait
/// on the owner, and the fullest 5-hour limit. A click opens the Board window.
struct BoardRow: View {
    @Environment(Fleet.self) private var fleet
    @Environment(Agents.self) private var agents
    @Environment(\.openWindow) private var openWindow

    /// Open tasks for you, and changes that wait for Confirm.
    private var forYou: Int { fleet.feed.forYou }

    var body: some View {
        PlaceRow(title: "Board", systemImage: "checklist", caption: caption, alert: forYou > 0) {
            openWindow(id: "board")
        } trailing: {
            if let fullest { UsageMeter(limit: fullest, compact: true) }
        }
        .help("Tasks for you, usage, messages (⌘⇧B)")
    }

    private var caption: String {
        if !fleet.feed.loaded { return "Tasks, usage, messages" }
        return forYou > 0 ? "\(forYou) for you" : "Nothing waits on you"
    }

    /// The most used 5-hour limit of all logins.
    private var fullest: Agents.Limit? {
        agents.accounts.compactMap { $0.limits.first(where: \.isFiveHour) }.max { $0.percent < $1.percent }
    }
}
