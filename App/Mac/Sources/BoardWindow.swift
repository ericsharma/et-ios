import AppKit
import SwiftUI

/// The Board window on the Mac (⌘⇧B, PLAN-board): opening a session brings
/// a main window forward with it, as the Logbook does.
struct BoardScene: View {
    @Environment(Fleet.self) private var fleet
    @Environment(\.openWindow) private var openWindow
    @State private var board: BoardModel?

    var body: some View {
        Group {
            if let board {
                BoardView(board: board, machines: { fleet.machines.map(\.name) }) { machine, name, fresh in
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
        let main = NSApp.windows.first { $0.isVisible && !["Board", "Logbook", "Debug Log", "Send Files"].contains($0.title) && $0.contentView != nil }
        if let main {
            fleet.requestedRef = ref
            main.makeKeyAndOrderFront(nil)
        } else {
            openWindow(value: ref)
        }
    }
}
