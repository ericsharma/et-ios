import SwiftUI

/// ⋯ → Board on the iPhone and iPad (the view is `BoardUI/BoardView`).
struct BoardScreen: View {
    let session: SessionController
    let agents: Agents?
    let done: () -> Void
    @State private var board: BoardModel

    init(session: SessionController, agents: Agents?, done: @escaping () -> Void) {
        self.session = session
        self.agents = agents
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
        }, done: done)
    }
}
