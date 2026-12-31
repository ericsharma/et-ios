import EtLink
import ETCore
import QuickLook
import SwiftUI

/// Home as the window's sidebar (docs/PLAN-focus.md D7): the Board and the
/// Logbook, what waits for the owner with Yes and Reply, then every session
/// as ranked. Or machine by machine.
struct Sidebar: View {
    static let byMachineKey = "home.byMachine"

    @Environment(Fleet.self) private var fleet
    @Environment(SharedFiles.self) private var files
    @Environment(Logbook.self) private var logbook
    @Environment(Agents.self) private var agents
    @Environment(\.openWindow) private var openWindow
    @Binding var selection: SessionRef?
    /// The dialogs are the window's: its menus open them too.
    let act: (SessionAction, SessionRef) -> Void
    let renameMachine: (String) -> Void
    @State private var replyTo: ReplyRequest?
    @State private var picking: SharedFilePick?
    /// A session whose Changes to show (Board #448).
    @State private var changesOf: SessionRef?
    @State private var catchingUp = false
    /// The machine a drag of files is over.
    @State private var dropTarget: String?
    @AppStorage(Self.byMachineKey) private var byMachine = false
    @AppStorage("home.showQuiet") private var showQuiet = false
    /// Files is closed until opened (PLAN-ui-cleanup M4); remembered.
    @AppStorage("filesExpanded") private var filesExpanded = false

    private var feed: AgentFeed { fleet.feed }

    var body: some View {
        // A row that moves to another group is still selected; a click beside
        // the rows closes nothing.
        List(selection: Binding(get: { selection }, set: { if let ref = $0 { selection = ref } })) {
            // Places first (PLAN-ui-cleanup M1).
            Section {
                BoardRow()
                LogbookRow()
                CatchUpRow(feed: feed.catchUp) { catchingUp = true }
            }
            if byMachine { machines } else { ranked }
            watching
            filesSection
        }
        .listStyle(.sidebar)
        .animation(.snappy, value: feed.rows.map(\.id))
        // Nothing moves under the pointer: a click on Yes is for the card that
        // was there.
        .background { PointerArea { moving in if moving { feed.hold = true } else { letGo() } } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                let sends = fleet.sends.filter { $0.session == nil }
                if !sends.isEmpty {
                    VStack(spacing: 8) { ForEach(sends) { MachineSendRow(send: $0) } }
                        .padding(.horizontal, 12).padding(.top, 8)
                }
                StatusLine()
            }
        }
        .toolbar {
            ToolbarItem {
                Toggle(isOn: $byMachine) { Label("By Machine", systemImage: "server.rack") }
                    .help(byMachine ? "Show the sessions by need" : "Show the sessions by machine")
            }
        }
        .quickLookPreview(Binding(get: { files.preview }, set: { files.preview = $0 }))
        .sheet(item: $replyTo) { request in
            ReplySheet(request: request, words: Dictation(names: fleet.spokenNames)) {
                // Moved on: the text is under the agent's page now.
                await fleet.answer(request.row, request.ask, with: $0, keep: true).settled
            }
        }
        .sheet(item: $changesOf) { ref in
            changesPage(ref)
        }
        .sheet(isPresented: $catchingUp) {
            CatchUpView(feed: feed.catchUp) { showRoute($0, fleet: fleet, openWindow: openWindow) }
        }
        .sheet(item: $picking) { pick in
            SharedFilePicker(pick: pick, files: files, machines: fleet.machines)
                .environment(\.rankedSessions, feed.picks)
        }
        // The files again every 30 s, when connected, and after each send.
        .task(id: fleet.phase) {
            guard fleet.phase == .ready else { return }
            while !Task.isCancelled {
                files.reload()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: fleet.sends.count) { old, new in if new < old { files.reload() } }
        .onChange(of: files.notice) { _, notice in
            guard let notice else { return }
            fleet.flash(notice)
            files.notice = nil
        }
        // On the List, not the Logbook's row: a List may not build a row that
        // is scrolled out of view.
        .task(id: fleet.phase) {
            guard fleet.phase == .ready else { return }
            await logbook.watch()
        }
        // Agents too: the strip over a terminal needs it running.
        .task { await agents.watch() }
        .onChange(of: logbook.notice) { _, notice in
            guard let notice else { return }
            fleet.flash(notice)
            logbook.notice = nil
        }
        .alert("Restore", isPresented: Binding(get: { fleet.mmRestoreOutput != nil }, set: { if !$0 { fleet.mmRestoreOutput = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(fleet.mmRestoreOutput ?? "")
        }
    }

    private func letGo() {
        feed.hold = false
        fleet.rerank()
    }

    // MARK: - Ranked

    /// Watch for this (Board #353): the machines' watches, every 15 s.
    private var watching: some View {
        WatchSection(watches: fleet.watches, open: { selection = SessionRef(machine: $0, name: $1) }, failed: { fleet.flash($0) })
            .task(id: fleet.phase) {
                guard fleet.phase == .ready else { return }
                while !Task.isCancelled {
                    await fleet.watches.refresh()
                    try? await Task.sleep(for: .seconds(15))
                }
            }
    }

    @ViewBuilder private var ranked: some View {
        if feed.waiting > 0 {
            Section(feed.headline) {
                ForEach(feed.confirms) { ConfirmCard(confirm: $0, answer: board).card() }
                ForEach(feed.rows(in: .asks)) { row in
                    item(row) {
                        if row.asksLive, !feed.live.asks(machine: row.machine, name: row.name).isEmpty {
                            LiveAskCards(live: feed.live, row: row) { selection = SessionRef(row) }
                                .padding(.vertical, 2)
                        } else {
                            AskCard(row: row, open: { selection = SessionRef(row) }, yes: { await yes(row, $0) },
                                    reply: { replyTo = $0 }, notNow: { notNow(row) })
                                .card()
                        }
                    }
                }
                ForEach(feed.questions) { task in
                    QuestionCard(task: task, answer: board) { showRoute($0, fleet: fleet, openWindow: openWindow) }.card()
                }
                ForEach(feed.review) { task in
                    ReviewCard(task: task, answer: board) { showRoute($0, fleet: fleet, openWindow: openWindow) }.card()
                }
            }
        }
        group(.working, "Working")
        group(.done, "Finished")
        group(.read, "Seen")
        tasksForYou
        restoreRow
        let quiet = feed.rows(in: .quiet)
        if !quiet.isEmpty {
            Section("\(quiet.count) quiet", isExpanded: $showQuiet) {
                ForEach(quiet) { row in item(row) { home(row) } }
            }
        }
        let silent = fleet.machines.filter { $0.error != nil }
        if !silent.isEmpty {
            Text("Not answering: \(silent.map { Nicknames.shared.machine($0.name) }.formatted(.list(type: .and)))")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func group(_ group: AgentGroup, _ title: String) -> some View {
        let rows = feed.rows(in: group)
        if !rows.isEmpty {
            Section(title) {
                ForEach(rows) { row in item(row) { home(row) } }
            }
        }
    }

    /// The Board's open tasks for the owner, as on the iPhone's Home.
    @ViewBuilder private var tasksForYou: some View {
        if feed.tasksForYou > 0 {
            Section {
                Button { openWindow(id: "board") } label: {
                    HStack {
                        Label("\(feed.tasksForYou) Board task\(feed.tasksForYou == 1 ? "" : "s") for you", systemImage: "checklist")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open the Board (⌘⇧B)")
            }
        }
    }

    /// The hub's checkpoint has sessions that do not run.
    @ViewBuilder private var restoreRow: some View {
        if let missing = fleet.closedSessions.missing {
            ClosedSessions(desk: fleet, missing: missing)
        }
    }

    // MARK: - By machine

    @ViewBuilder private var machines: some View {
        restoreRow
        ForEach(fleet.machines) { machine in
            // A machine with no sessions is just its header: still a place to
            // drop files.
            Section {
                if machine.connecting {
                    Text("Connecting…").font(.caption).foregroundStyle(.secondary)
                } else if let error = machine.error {
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
                }
                ForEach(feed.listed(by: [machine])) { row in item(row) { home(row, machine: false) } }
            } header: {
                // Files dropped on a machine go to its ~/etd-downloads.
                Text(Nicknames.shared.machine(machine.name))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .background(dropTarget == machine.name ? Theme.accent.opacity(0.3) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5))
                    .dropDestination(for: URL.self) { urls, _ in
                        drop(urls, on: machine.name)
                    } isTargeted: { over in
                        if over { dropTarget = machine.name } else if dropTarget == machine.name { dropTarget = nil }
                    }
                    .help("Drop files here to send them to \(machine.name)")
                    .contextMenu {
                        Button("Rename Machine…") { renameMachine(machine.name) }
                    }
            }
        }
    }

    // MARK: - A session

    private func home(_ row: AgentFeed.Row, machine: Bool = true) -> some View {
        HomeRow(row: row, here: SessionRef(row) == selection, machine: machine, others: fleet.others(row))
            .padding(.vertical, 2)
    }

    /// A row or a card: a click opens it, files dropped on it go to its
    /// machine.
    private func item(_ row: AgentFeed.Row, @ViewBuilder content: () -> some View) -> some View {
        content()
            .tag(SessionRef(row))
            .dropDestination(for: URL.self) { urls, _ in drop(urls, on: row.machine) }
            .contextMenu { menu(row) }
            // For Changes in its menu (Board #448): at most once a minute.
            .task { await feed.refreshChanges(machine: row.machine, name: row.name, host: try? fleet.direct(row.machine)) }
    }

    /// A tap on a hunk or a line goes into the session's Message field.
    @ViewBuilder private func changesPage(_ ref: SessionRef) -> some View {
        if let folder = feed.changesFolder(machine: ref.machine, name: ref.name) {
            SessionChangesPage(machine: ref.machine, session: ref.name,
                               ask: { try await fleet.direct(ref.machine).folderChanges(session: ref.name, folder: folder, sinceStart: $0) },
                               quote: { fleet.reader.setDraft(DiffQuote.adding($0, to: fleet.reader.draft(of: ref)), of: ref) },
                               found: { feed.took($0, machine: ref.machine, name: ref.name) })
                .frame(minWidth: 560, minHeight: 620)
        } else {
            Text("No folder of \(ref.name) is known, or it is on Do not record.").padding()
        }
    }

    @ViewBuilder private func menu(_ row: AgentFeed.Row) -> some View {
        if row.managed { managedMenu(row) } else { terminalMenu(row) }
    }

    /// A managed session has no terminal: no rename on the machine, move or
    /// end, but Close while it runs (plans/012).
    @ViewBuilder private func managedMenu(_ row: AgentFeed.Row) -> some View {
        let ref = SessionRef(row)
        Button("Open in New Window") { openWindow(value: ref) }
        Button("Open View Only") { openWindow(id: ViewOnlyWindow.scene, value: ref) }
        if logbook.newest(machine: row.machine, mmSession: row.name) != nil {
            Button("Open in Logbook") { showRoute(.logbook(machine: row.machine, session: row.name), fleet: fleet, openWindow: openWindow) }
        }
        Divider()
        Button("Rename…") { act(.rename, ref) }
        Button("Copy Name") { Clipboard.copy(ref.id) }
        if feed.live.session(machine: row.machine, name: row.name)?.can(.close) == true {
            Divider()
            Button("Close…", role: .destructive) { act(.close, ref) }
        }
    }

    @ViewBuilder private func terminalMenu(_ row: AgentFeed.Row) -> some View {
        let ref = SessionRef(row)
        Button("Open in New Window") { openWindow(value: ref) }
        Button("Open View Only") { openWindow(id: ViewOnlyWindow.scene, value: ref) }
        if row.ask != nil { Button("Not Now") { notNow(row) } }
        if feed.isOnBoard(machine: row.machine, name: row.name) { Button("Message…") { act(.message, ref) } }
        if logbook.newest(machine: row.machine, mmSession: row.name) != nil {
            Button("Open in Logbook") { showRoute(.logbook(machine: row.machine, session: row.name), fleet: fleet, openWindow: openWindow) }
        }
        if let count = feed.changesCount(machine: row.machine, name: row.name) {
            Button("Changes · \(count) file\(count == 1 ? "" : "s")…") { changesOf = ref }
        }
        Divider()
        Button("Rename…") { act(.rename, ref) }
        Button("Rename on Machine…") { act(.renameOnMachine, ref) }
        Button("Copy Name") { Clipboard.copy(ref.id) }
        if fleet.machines.count > 1 { Button("Move to…") { act(.move, ref) } }
        Divider()
        Button("End Session…", role: .destructive) { act(.end, ref) }
    }

    private func drop(_ urls: [URL], on machine: String) -> Bool {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return false }
        fleet.send(files, to: machine, session: nil)
        return true
    }

    // MARK: - Answers: the list moves at once, also under the pointer

    private func yes(_ row: AgentFeed.Row, _ ask: AgentFeed.Ask) async {
        feed.hold = false
        _ = await fleet.answer(row, ask, with: "Yes")
    }

    private func notNow(_ row: AgentFeed.Row) {
        feed.putAside(row)
        letGo()
    }

    private func board(_ op: BoardOp) async {
        if let error = await feed.answer(op) { fleet.flash(error) }
    }

    // MARK: - Files

    /// Every file sent to any machine (PLAN-files §4.7): click for Quick
    /// Look, right-click for the rest.
    private var filesSection: some View {
        Section(isExpanded: $filesExpanded) {
            if files.items.isEmpty {
                Text(files.loading ? "Loading…" : "No files yet. Drop one on a session or a terminal.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(files.items) { item in
                SharedFileRow(item: item, progress: files.busy[item.id])
                    .contentShape(Rectangle())
                    .onTapGesture { files.open(item) }
                    .contextMenu {
                        SharedFileActions(item: item, files: files, machines: fleet.machines, picking: $picking)
                    }
                    .help(item.machine + ":" + item.path)
            }
            if !files.unanswered.isEmpty {
                Text("Not answering: \(files.unanswered.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text("Files")
                Spacer()
                if files.loading { ProgressView().controlSize(.mini) }
                Button { files.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Refresh the file list")
            }
        }
    }
}

/// Says when the pointer moves over the view, and when it has left it or rests
/// there. AppKit's own tracking: it works under a List too.
private struct PointerArea: NSViewRepresentable {
    let moving: (Bool) -> Void

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ area: Area, context: Context) { area.moving = moving }

    final class Area: NSView {
        var moving: (Bool) -> Void = { _ in }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { moved() }
        override func mouseMoved(with event: NSEvent) { moved() }
        override func mouseExited(with event: NSEvent) { stopped() }

        private func moved() {
            moving(true)
            NSObject.cancelPreviousPerformRequests(withTarget: self)
            perform(#selector(stopped), with: nil, afterDelay: 5)
        }

        @objc private func stopped() {
            NSObject.cancelPreviousPerformRequests(withTarget: self)
            moving(false)
        }
    }
}

extension View {
    /// The Mac's sidebar (and the menu bar) gives its rows no background.
    func card() -> some View {
        padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .padding(.vertical, 2)
    }
}
