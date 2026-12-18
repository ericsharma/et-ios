import SwiftUI

/// ⋯ → Board on the iPhone and iPad (the view is `BoardUI/BoardView`).
struct BoardScreen: View {
    let session: SessionController
    let done: () -> Void
    @State private var board: BoardModel

    init(session: SessionController, done: @escaping () -> Void) {
        self.session = session
        self.done = done
        _board = State(initialValue: BoardModel(host: { session.archiveHost() }, log: { session.log.add($0) }))
    }

    var body: some View {
        BoardView(board: board, machines: { session.machines.map(\.name) }, openSession: { machine, name, fresh in
            Task {
                // A session just started: list it first, so the page keeps it.
                if fresh { await session.refreshMachines() }
                session.openMm(machine: machine, name: name)
                done()
            }
        }, done: done)
    }
}
