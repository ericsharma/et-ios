import ETCore
import SwiftUI

/// ⋯ → Board on the iPhone and iPad (the view is `BoardUI/BoardView`).
struct BoardScreen: View {
    let session: SessionController
    let agents: Agents?
    /// A task or a Confirm to show (a push, the widget, Home's Read more).
    @Binding var opening: AppRoute?
    let done: () -> Void
    @State private var board: BoardModel

    init(session: SessionController, agents: Agents?, opening: Binding<AppRoute?>, done: @escaping () -> Void) {
        self.session = session
        self.agents = agents
        _opening = opening
        self.done = done
        _board = State(initialValue: BoardModel(host: { session.archiveHost() }, log: { session.log.add($0) }, onOverview: {
            session.feed.take($0)
            session.rerank()
        }))
    }

    var body: some View {
        BoardView(board: board, agents: agents, machines: { session.machines.map(\.name) }, openSession: { machine, name, fresh in
            Task {
                // A session just started: list it first, so the page keeps it.
                if fresh { await session.refreshMachines() }
                session.openMm(machine: machine, name: name)
                done()
            }
        }, openLogbook: { machine, name in
            // The session screen replaces the Board with the Logbook.
            session.requested = .logbook(machine: machine, session: name)
        }, opening: $opening, done: done)
    }
}
