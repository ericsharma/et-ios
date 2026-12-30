import AppKit
import ETCore
import SwiftUI

/// E.T. in the menu bar (plans/007): how many things wait for the owner,
/// and their cards, answered from there: what an agent asks (Yes, or Open
/// for more), a Pi extension's dialog (LiveDesk, plans/011), a Confirm
/// (Confirm, Deny) and a delivery (Accept, Read more). Each goes its own
/// way, as on Home; a window's view-only mode does not apply here, since
/// nothing is typed into a terminal.
struct MenuBarView: View {
    @Environment(Fleet.self) private var fleet
    @Environment(\.openWindow) private var openWindow

    private var feed: AgentFeed { fleet.feed }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    switch fleet.phase {
                    case .ready:
                        if feed.waiting == 0 {
                            Label("Nothing waits for you", systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary).padding(.vertical, 8)
                        } else {
                            Text(feed.headline).font(.headline)
                        }
                    case .connecting(let text): Label(text, systemImage: "antenna.radiowaves.left.and.right").foregroundStyle(.secondary)
                    case .failed(let text): Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    case .unpaired: Text("E.T. is not set up yet.").foregroundStyle(.secondary)
                    }
                    ForEach(feed.confirms) { ConfirmCard(confirm: $0, answer: board).card() }
                    ForEach(feed.rows(in: .asks)) { row in
                        if row.asksLive, !feed.live.asks(machine: row.machine, name: row.name).isEmpty {
                            LiveAskCards(live: feed.live, row: row) { open(row) }
                        } else {
                            // Reply opens the session: a sheet does not belong in the menu.
                            AskCard(row: row, open: { open(row) }, yes: { await yes(row, $0) },
                                    reply: { _ in open(row) }, notNow: { feed.putAside(row) })
                                .card()
                        }
                    }
                    ForEach(feed.questions) { task in
                        QuestionCard(task: task, answer: board) { route in
                            activate()
                            showRoute(route, fleet: fleet, openWindow: openWindow)
                        }
                        .card()
                    }
                    ForEach(feed.review) { task in
                        ReviewCard(task: task, answer: board) { route in
                            activate()
                            showRoute(route, fleet: fleet, openWindow: openWindow)
                        }
                        .card()
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: 520)
            Divider()
            HStack {
                Button("New Agent…") {
                    activate()
                    fleet.newAgentRequested = true
                    if !Self.hasMainWindow { openWindow(id: Self.mainScene) }
                }
                Spacer()
                Button("Open E.T.") {
                    activate()
                    if !Self.hasMainWindow { openWindow(id: Self.mainScene) }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(10)
        }
        .frame(width: 380)
    }

    /// The main windows' scene (`WindowGroup` with an id).
    static let mainScene = "main"

    /// A main window is open (not the Board, Logbook, log, Send Files or Settings).
    private static var hasMainWindow: Bool {
        let others = ["board", "logbook", "log", "send", "com_apple_SwiftUI_Settings_window"]
        return NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !others.contains($0.identifier?.rawValue ?? "") }
    }

    private func activate() {
        NSApp.activate()
    }

    private func open(_ row: AgentFeed.Row) {
        activate()
        showInMainWindow(SessionRef(row), fleet: fleet, openWindow: openWindow)
    }

    private func yes(_ row: AgentFeed.Row, _ ask: AgentFeed.Ask) async {
        _ = await fleet.answer(row, ask, with: "Yes")
    }

    private func board(_ op: BoardOp) async {
        if let error = await feed.answer(op) { fleet.flash(error) }
    }
}

/// The menu bar's icon: a bell, with the count of what waits.
struct MenuBarLabel: View {
    @Environment(Fleet.self) private var fleet

    var body: some View {
        let count = fleet.phase == .ready ? fleet.feed.waiting : 0
        if count > 0 {
            Label("\(count)", systemImage: "bell.badge.fill").labelStyle(.titleAndIcon)
                .help("\(count) wait for you")
        } else {
            Image(systemName: "bell")
                .help("E.T.: nothing waits for you")
        }
    }
}
