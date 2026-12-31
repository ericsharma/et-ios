import ETCore
import SwiftUI

/// The first screen (docs/PLAN-focus.md §3.1): who needs you, then who
/// works, then the rest; shells and old agents in one closed row. The button
/// in the header shows the same sessions by machine. On a wide iPad this is
/// the sidebar, beside the session (D7).
struct HomeView: View {
    let session: SessionController
    /// The Board, or a page on it.
    let openBoard: (AppRoute) -> Void
    @AppStorage(HomeView.byMachineKey) private var byMachine = false

    static let byMachineKey = "home.byMachine"

    var body: some View {
        Group {
            if byMachine {
                MachinesView(session: session)
            } else {
                AgentList(session: session, openBoard: openBoard) { row in
                    session.openMm(machine: row.machine, name: row.name)
                }
            }
        }
        .overlay {
            if session.machines.isEmpty, session.state == .connected { ProgressView() }
        }
    }
}

/// A tap on a session's title: the ranked list over it, to go anywhere.
struct AgentSwitcher: View {
    @Environment(\.dismiss) private var dismiss
    let session: SessionController
    let openBoard: (AppRoute) -> Void

    var body: some View {
        NavigationStack {
            AgentList(session: session, openBoard: { dismiss(); openBoard($0) }) { row in
                session.openMm(machine: row.machine, name: row.name)
                dismiss()
            }
            .navigationTitle(session.feed.headline)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        // Half of an iPad's sheet holds two questions and no session.
        .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad ? [.large] : [.medium, .large])
        .presentationSizing(.page)
    }
}

/// The ranked list: Home, and the sheet over a session.
struct AgentList: View {
    let session: SessionController
    let openBoard: (AppRoute) -> Void
    let open: (AgentFeed.Row) -> Void
    @State private var actions = SessionActions()
    @AppStorage("home.showQuiet") private var showQuiet = false
    @State private var replyTo: ReplyRequest?
    @State private var catchingUp = false

    private var feed: AgentFeed { session.feed }

    var body: some View {
        List {
            if let standIn = session.standIn {
                Section {
                    Label(standIn, systemImage: "arrow.triangle.branch")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            // Back on this device (Board #351): what happened since, by project.
            if feed.catchUp.news > 0 {
                Section {
                    Button { catchingUp = true } label: {
                        HStack {
                            Label("Since you left: \(feed.catchUp.summary)", systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .tint(.primary)
                }
            }
            if feed.waiting > 0 {
                Section {
                    ForEach(feed.confirms) { ConfirmCard(confirm: $0, answer: board) }
                    ForEach(feed.rows(in: .asks)) { row in
                        if row.asksLive, !feed.live.asks(machine: row.machine, name: row.name).isEmpty {
                            LiveAskCards(live: feed.live, row: row) { open(row) }
                                .contextMenu { menu(row) }
                                .openRow(session.isOpen(row))
                        } else {
                            AskCard(row: row, open: { open(row) }, yes: { _ = await session.answer(row, $0, with: "Yes") },
                                    reply: { replyTo = $0 },
                                    notNow: { feed.putAside(row); session.rerank() })
                                .contextMenu { menu(row) }
                                .openRow(session.isOpen(row))
                        }
                    }
                    ForEach(feed.questions) { QuestionCard(task: $0, answer: board, open: openBoard) }
                    ForEach(feed.review) { ReviewCard(task: $0, answer: board, open: openBoard) }
                }
            }
            WatchSection(watches: session.watches, open: { session.openMm(machine: $0, name: $1) }, failed: { session.flash($0) })
            group(.working, "Working")
            group(.done, "Finished")
            group(.read, "Seen")
            if feed.tasksForYou > 0 {
                Section {
                    Button { openBoard(.board) } label: {
                        HStack {
                            Label("\(feed.tasksForYou) Board task\(feed.tasksForYou == 1 ? "" : "s") for you", systemImage: "checklist")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .tint(.primary)
                }
            }
            if let missing = session.closedSessions.missing {
                ClosedSessions(desk: session, missing: missing)
            }
            quiet
        }
        .listStyle(.insetGrouped)
        .animation(.snappy, value: feed.rows.map(\.id))
        // Rows do not move under a finger.
        .onScrollPhaseChange { _, phase in
            feed.hold = phase != .idle
            if phase == .idle { session.rerank() }
        }
        .refreshable {
            await session.refreshMachines()
            await session.newsInSession()
        }
        .sessionActions($actions, session: session)
        .sheet(item: $replyTo) { request in
            ReplySheet(request: request, words: Dictation()) {
                // Moved on: the text is under the agent's page now.
                await session.answer(request.row, request.ask, with: $0, keep: true).settled
            }
        }
        .sheet(isPresented: $catchingUp) {
            CatchUpView(feed: feed.catchUp) { route in
                if case .session(let machine, let name) = route { session.openMm(machine: machine, name: name) } else { openBoard(route) }
            }
        }
        .task {
            while !Task.isCancelled {
                if session.state == .connected {
                    await session.newsInSession()
                    // At most every 5 minutes: the Board's tasks; every 15 s
                    // the machines' watches.
                    await feed.catchUp.refresh()
                    await session.watches.refresh()
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .onDisappear { feed.hold = false }
    }

    @ViewBuilder private func group(_ group: AgentGroup, _ title: String) -> some View {
        let rows = feed.rows(in: group)
        if !rows.isEmpty {
            Section(title) {
                ForEach(rows) { row in button(row) }
            }
        }
    }

    /// Shells and agents with nothing new for a day, closed until opened.
    @ViewBuilder private var quiet: some View {
        let rows = feed.rows(in: .quiet)
        let silent = session.machines.filter { $0.error != nil }
        if !rows.isEmpty || !silent.isEmpty {
            Section {
                if !rows.isEmpty {
                    DisclosureGroup("\(rows.count) quiet", isExpanded: $showQuiet) {
                        ForEach(rows) { row in button(row) }
                    }
                    .foregroundStyle(.secondary)
                }
            } footer: {
                if !silent.isEmpty {
                    Text("Not answering: \(silent.map { Nicknames.shared.machine($0.name) }.formatted(.list(type: .and)))")
                }
            }
        }
    }

    private func button(_ row: AgentFeed.Row) -> some View {
        Button { open(row) } label: { HomeRow(row: row, here: session.isOpen(row)) }
            .tint(.primary) // not blue text
            .contextMenu { menu(row) }
            .openRow(session.isOpen(row))
            // For Changes in its long-press menu (Board #448): at most once a minute.
            .task { await feed.refreshChanges(machine: row.machine, name: row.name, host: try? session.direct(row.machine)) }
    }

    private func menu(_ row: AgentFeed.Row) -> some View {
        actions.menu($actions, session: session, machine: row.machine, name: row.name)
    }

    /// A card's answer to the Board.
    private func board(_ op: BoardOp) async {
        if let error = await feed.answer(op) { session.flash(error) }
    }
}

extension View {
    /// The session on the screen stands out in the list beside or over it.
    func openRow(_ open: Bool) -> some View { listRowBackground(open ? Theme.accent.opacity(0.22) : nil) }
}
