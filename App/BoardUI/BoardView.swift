import ETCore
import SwiftUI

/// The Board (PLAN-board T3, T4): what is for you, the repositories that are
/// not level on every machine, the logins' usage, the open tasks by project,
/// and messages to you. A task page has the thread, Reply, Start, Done, Give
/// to and Drop. A message from here wakes an idle agent. The iPhone shows it
/// full screen (⋯ → Board), the Mac in its own window (⌘⇧B). The agents are
/// on Home (docs/PLAN-focus.md P5); the Mac, which has no such list, still
/// has them here. Every row copies (long-press), every text selects, and a
/// ``` block has a Copy button. Select picks several tasks for one agent
/// (Board #220).
struct BoardView: View {
    let board: BoardModel
    /// Every machine's agent processes and logins; nil off an iroh server.
    var agents: Agents?
    let machines: () -> [String]
    /// Opens a manymux session; `fresh`: just started, so list it first.
    let openSession: (_ machine: String, _ name: String, _ fresh: Bool) -> Void
    /// Opens a session's newest transcript in the Logbook; nil: no Logbook.
    var openLogbook: ((_ machine: String, _ name: String) -> Void)?
    /// A task or a Confirm to show (a push, a link, Home's Read more); the
    /// Board sets it back to nil.
    var opening: Binding<AppRoute?> = .constant(nil)
    /// iPhone: closes the screen. Nil on the Mac.
    var done: (() -> Void)?
    @State private var path = NavigationPath()
    /// A Confirm a link named, until the list has it.
    @State private var wantedConfirm: UInt32?
    /// The Confirm a link named, marked.
    @State private var markedConfirm: UInt32?
    @State private var adding = false
    /// Select mode: the tasks picked for one agent.
    @State private var selecting = false
    @State private var picked: [UInt32] = []
    @State private var starting = false
    /// The search field (plans/005).
    @State private var query = ""
    /// Later's choices for this task, and its date sheet (Board #450).
    @State private var laterTask: BoardTask?
    @State private var laterDate: BoardTask?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                List {
                    if !query.isEmpty {
                        searchResults
                    } else {
                        if let error = board.error {
                            Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                        }
                        ForEach(board.sideErrors, id: \.self) { note in
                            Text(note).font(.footnote).foregroundStyle(.orange).textSelection(.enabled)
                        }
                        if let autopilot = board.autopilot {
                            Section {
                                NavigationLink(value: BoardPage.autopilot) { AutopilotCard(autopilot: autopilot) }
                                    .copyMenu((autopilot.machines ?? []).map(machineLine).joined(separator: "\n"))
                                if let next = autopilot.next {
                                    let why = autopilot.nextWhy.flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
                                    NavigationLink(value: next) { Text("Next: #\(next)\(why)").font(.caption) }
                                }
                            }
                        }
                        if !board.confirms.isEmpty {
                            Section {
                                ForEach(board.confirms) { confirm in
                                    // One answer at a time: a swipe while a tap's answer is on its way does nothing.
                                    let busy = board.confirming.contains(confirm.id)
                                    ConfirmRow(confirm: confirm, busy: busy) { yes in await board.confirm(confirm, yes: yes) }
                                        .id(Self.confirmRow(confirm.id))
                                        .listRowBackground(markedConfirm == confirm.id ? Color.orange.opacity(0.15) : nil)
                                        .copyMenu(confirm.what)
                                        .swipeActions(edge: .leading) {
                                            Button("Confirm", systemImage: "checkmark") { Task { await board.confirm(confirm, yes: true) } }.tint(.green)
                                                .disabled(busy)
                                        }
                                        .swipeActions(edge: .trailing) {
                                            Button("Deny", systemImage: "xmark") { Task { await board.confirm(confirm, yes: false) } }.tint(.red)
                                                .disabled(busy)
                                        }
                                }
                            } header: {
                                Text("To confirm")
                            } footer: {
                                Text("A shell asked for these owner-only changes. Unanswered, nothing happens after 10 minutes.")
                            }
                        }
                        if !board.review.isEmpty {
                            Section("To review") {
                                ForEach(board.review) { task in
                                    NavigationLink(value: task.id) { TaskRow(task: task) }
                                        .copyMenu("#\(task.id) \(task.title)")
                                        .swipeActions(edge: .leading) {
                                            // A child's answer is its parent's to take.
                                            if BoardRules.canReview(state: task.status.state, parentWaits: task.parentWaits) {
                                                Button("Accept", systemImage: "checkmark") { Task { await board.change(task.id, .accept(tip: task.status.tip)) } }.tint(.green)
                                            }
                                        }
                                }
                            }
                        }
                        Section("For you") {
                            if board.forYou.isEmpty {
                                Text(board.loaded ? "Nothing waits on you" : "Loading…").foregroundStyle(.secondary)
                            }
                            ForEach(board.forYou) { task in
                                taskLink(task)
                                    .swipeActions(edge: .leading) {
                                        if !selecting, !task.status.closed, !task.status.held {
                                            Button("Later", systemImage: "clock") { laterTask = task }.tint(.indigo)
                                        }
                                    }
                                if !selecting, task.asks { BoardChoices(task: task, board: board) }
                            }
                            if !selecting, !board.later.isEmpty {
                                LaterRows(tasks: board.later) { id in Task { await board.change(id, .reopen) } }
                            }
                        }
                        if !board.inbox.isEmpty {
                            Section {
                                ForEach(board.inbox) { message in MessageRow(message: message) { path.append($0) } }
                            } header: {
                                HStack {
                                    Text("Messages")
                                    Spacer()
                                    Button("Mark read") { Task { await board.markRead() } }.font(.caption)
                                }
                            }
                        }
                        if !board.repos.isEmpty {
                            ReposSection(board: board) { machine, name in openSession(machine, name, true) }
                        }
                        if let agents {
                            Section("Usage") {
                                // A login E.T. cannot read is a note on the Usage page.
                                ForEach(agents.accounts.filter { $0.account.email != nil }) { usage in
                                    LoginRow(usage: usage).copyMenu(usage.account.email ?? "")
                                }
                                NavigationLink(value: BoardPage.usage) {
                                    Text(agents.accounts.isEmpty ? "Logins and machines" : "Resets, machines, what works")
                                }
                            }
                        }
                        ForEach(board.projects, id: \.self) { project in
                            Section(project.isEmpty ? "Tasks" : project) {
                                ForEach(board.tasks(in: project), id: \.item.id) { row in taskLink(row.item, depth: row.depth) }
                            }
                        }
                        closedSection
                    }
                }
                .searchable(text: $query, prompt: "#12, words, project, who")
                .refreshable { await board.refresh() }
                .onChange(of: confirmWatch, initial: true) { _, _ in showConfirm(proxy) }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting { startBar }
            }
            .navigationTitle("Board")
            .boardInlineTitle()
            .navigationDestination(for: UInt32.self) { id in
                TaskPage(board: board, id: id, machines: machines(), openSession: openSession, openLogbook: openLogbook)
            }
            .navigationDestination(for: TaskChanges.self) { page in
                ChangesPage(board: board, id: page.id)
            }
            .navigationDestination(for: BoardPage.self) { page in
                switch page {
                case .autopilot: AutopilotPage(board: board) { path.append($0) }
                case .usage: if let agents { UsagePage(agents: agents) { since in try await board.usage(since: since, task: nil) } }
                }
            }
            .toolbar {
                if let done {
                    ToolbarItem(placement: .cancellationAction) { Button("Done", action: done) }
                }
                ToolbarItem(placement: .primaryAction) {
                    if selecting {
                        Button("Cancel") { stopSelecting() }
                    } else {
                        Button("Select", systemImage: "checklist") { selecting = true }
                            .help("Pick several tasks for one agent")
                    }
                }
                if !selecting {
                    ToolbarItem(placement: .primaryAction) {
                        Button("New task", systemImage: "plus") { adding = true }
                    }
                }
            }
            .sheet(isPresented: $adding) {
                NewTaskSheet(agents: board.agents, projects: board.knownProjects, autopilot: board.autopilot != nil) { task in
                    await board.add(task)
                }
            }
            .confirmationDialog(laterTask.map { "Later: #\($0.id) \($0.title)" } ?? "Later",
                                isPresented: Binding(get: { laterTask != nil }, set: { if !$0 { laterTask = nil } }),
                                titleVisibility: .visible, presenting: laterTask) { task in
                LaterButtons { until in Task { await board.later(task.id, until: until) } } pickDate: { laterDate = task }
            } message: { _ in
                Text("It leaves the lists until then, and comes back on top with one push.")
            }
            .sheet(item: $laterDate) { task in
                LaterDateSheet(task: task) { until in Task { await board.later(task.id, until: until) } }
            }
        }

        .overlay(alignment: .bottom) {
            if let working = board.working {
                BoardWorking(what: working.what, since: working.since)
            } else if let notice = board.notice {
                Text(notice)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 16)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(3))
                        if board.notice == notice { board.notice = nil }
                    }
            }
        }
        .task { await board.watch() }
        .task { await agents?.watch() }
        #if DEBUG
        .task {
            // `--board-autopilot` (DebugBoard): Autopilot's page.
            if CommandLine.arguments.contains("--board-autopilot") { path.append(BoardPage.autopilot) }
            // `--board-later [date]` (DebugBoard): Later's choices for the first task for you, or its date sheet.
            let args = CommandLine.arguments
            // `--board-tokens` (DebugBoard): the Usage page with the tokens of `--board-usage <file>`.
            if args.contains("--board-tokens") { path.append(BoardPage.usage) }
            if let at = args.firstIndex(of: "--board-later") {
                try? await Task.sleep(for: .seconds(2))
                let task = board.forYou.first
                if args.indices.contains(at + 1), args[at + 1] == "date" { laterDate = task } else { laterTask = task }
            }
        }
        #endif
        .onChange(of: opening.wrappedValue, initial: true) { _, route in
            guard let route else { return }
            opening.wrappedValue = nil
            go(route)
        }
    }

    /// The Board's own pages.
    private enum BoardPage: Hashable {
        case autopilot, usage
    }

    /// A Confirm's row, to scroll to.
    private static func confirmRow(_ id: UInt32) -> String { "confirm/\(id)" }

    /// A task's page, or a Confirm marked at the top (plans/003).
    private func go(_ route: AppRoute) {
        path = NavigationPath()
        markedConfirm = nil
        switch route {
        case .boardTask(let id): path.append(id)
        case .boardChanges(let id):
            path.append(id)
            path.append(TaskChanges(id: id))
        case .boardConfirm(let id): wantedConfirm = id
        default: break
        }
    }

    /// What `showConfirm` waits for: the Board's answer with the Confirm.
    private var confirmWatch: [UInt32] {
        [wantedConfirm ?? 0, board.loaded && board.error == nil ? 1 : 0] + board.confirms.map(\.id)
    }

    private func showConfirm(_ proxy: ScrollViewProxy) {
        guard let id = wantedConfirm, board.loaded, board.error == nil else { return }
        wantedConfirm = nil
        guard board.confirms.contains(where: { $0.id == id }) else {
            board.notice = "Confirm #\(id) no longer waits: it was answered, or 10 minutes passed"
            return
        }
        markedConfirm = id
        withAnimation { proxy.scrollTo(Self.confirmRow(id), anchor: .top) }
    }

    @ViewBuilder
    private func taskLink(_ task: BoardTask, depth: Int = 0) -> some View {
        if selecting {
            pickRow(task, depth: depth)
        } else {
            NavigationLink(value: task.id) { TaskRow(task: task, depth: depth, waitsOn: board.waitsOn(task)) }
                .copyMenu("#\(task.id) \(task.title)")
                .swipeActions {
                    // Not a delivery (Accept), not a task an agent has, not a child's answer,
                    // not a question: a done with no answer tells its agent nothing.
                    if BoardRules.canSwipeDone(state: task.status.state, parentWaits: task.parentWaits), !task.asks {
                        Button("Done", systemImage: "checkmark") { Task { await board.change(task.id, .done(note: "")) } }.tint(.green)
                    }
                }
        }
    }

    /// The search's answer: every task the Board gave, closed ones once
    /// Show closed is on.
    @ViewBuilder private var searchResults: some View {
        let found = board.search(query)
        Section {
            if found.isEmpty { Text("No task has that").foregroundStyle(.secondary) }
            ForEach(found) { task in taskLink(task) }
        } header: {
            Text(found.count == 1 ? "1 task" : "\(found.count) tasks")
        } footer: {
            if !board.showClosed {
                Button("Search closed tasks too") { Task { await board.setShowClosed(true) } }.font(.caption)
            }
        }
    }

    /// Done and dropped tasks, read only while it is on.
    @ViewBuilder private var closedSection: some View {
        Section {
            Toggle("Show closed tasks", isOn: Binding(get: { board.showClosed }, set: { on in Task { await board.setShowClosed(on) } }))
            if board.showClosed {
                if board.closed.isEmpty { Text(board.loaded ? "No closed tasks" : "Loading…").foregroundStyle(.secondary) }
                ForEach(board.closed) { task in taskLink(task) }
            }
        }
    }

    // MARK: Select (Board #220)

    /// Most tasks one agent takes (etd's `MAX_WITH` + 1).
    private static let maxPicked = 10

    /// A task with no agent on it, open or waiting.
    private func pickable(_ task: BoardTask) -> Bool {
        !task.status.closed && !task.status.held && task.status.state != "review"
    }

    private func pickRow(_ task: BoardTask, depth: Int) -> some View {
        let on = picked.contains(task.id)
        let full = !on && picked.count >= Self.maxPicked
        return Button {
            if on { picked.removeAll { $0 == task.id } } else { picked = (picked + [task.id]).sorted() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .accessibilityLabel(on ? "Picked" : "Not picked")
                TaskRow(task: task, depth: depth)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!pickable(task) || full)
        .opacity(pickable(task) ? 1 : 0.4)
    }

    private var startBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(picked.isEmpty ? "Pick the tasks for one agent" : "\(picked.count) task\(picked.count == 1 ? "" : "s") for one agent")
                    .font(.subheadline.weight(.semibold))
                Text(picked.isEmpty ? "It does them one after the other, in one session (up to \(Self.maxPicked))." : idsText(picked))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let error = board.error {
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
            Menu {
                Section("Start one agent on") {
                    ForEach(machines(), id: \.self) { machine in
                        Button(machine) { startPicked(on: machine) }
                    }
                }
            } label: {
                Label("Start", systemImage: "play.circle.fill").font(.headline)
            }
            .fixedSize()
            .disabled(picked.isEmpty || starting || board.working != nil)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }

    private func startPicked(on machine: String) {
        let ids = picked
        starting = true
        Task {
            await board.busy("Starting \(idsText(ids)) on \(machine)") {
                let started = await board.start(ids, on: machine)
                starting = false
                // Not started: the error is at the top, and the picks stay.
                guard let started else { return }
                stopSelecting()
                // An older etd started only the first: stay, so its error shows.
                guard board.error == nil else { return }
                // etd makes the manymux session after it answers.
                try? await Task.sleep(for: .seconds(2))
                board.notice = "Started \(idsText(ids)) on \(started.machine)"
                openSession(started.machine, started.session, true)
            }
        }
    }

    private func stopSelecting() {
        selecting = false
        picked = []
    }
}

/// The Board as the screens show it; refreshes every 10 s while shown.
@MainActor @Observable
final class BoardModel {
    private(set) var forYou: [BoardTask] = []
    /// The tasks that wait for a date (Board #450): out of the lists.
    private(set) var later: [BoardTask] = []
    private(set) var agents: [BoardAgent] = []
    private(set) var open: [BoardTask] = []
    private(set) var inbox: [BoardMessage] = []
    /// Delivered, waiting on the owner (PLAN-autopilot §3.6).
    private(set) var review: [BoardTask] = []
    /// Owner-only changes a shell asked for (PLAN-autopilot §4.1).
    private(set) var confirms: [BoardConfirm] = []
    /// The `autopilot` reply; nil while this etd has no Autopilot.
    private(set) var autopilot: BoardReply?
    /// The repositories on two or more machines; empty before etd 0.0.40.
    private(set) var repos: [BoardRepo] = []
    /// Done and dropped tasks, newest first; read only while `showClosed`.
    private(set) var closed: [BoardTask] = []
    private(set) var showClosed = false
    /// Why Autopilot or the repositories didn't answer the last refresh:
    /// their part keeps what it had, the rest of the Board still shows.
    private(set) var sideErrors: [String] = []
    /// Confirms whose answer is on its way.
    private(set) var confirming: Set<UInt32> = []
    private(set) var loaded = false
    var error: String?
    /// A short line over the screen ("Woke trigkey/claude").
    var notice: String?
    /// A change on its way, in words ("Starting #12 on trigkey"), and since
    /// when: a start takes about 5 s, so the Board shows a spinner and its
    /// buttons wait (Board #461).
    private(set) var working: (what: String, since: Date)?
    private let host: () -> IrohHost?
    private let log: (String) -> Void
    /// Each overview it reads: Home and the widget have the same.
    private let onOverview: (BoardReply) -> Void

    init(host: @escaping () -> IrohHost?, log: @escaping (String) -> Void, onOverview: @escaping (BoardReply) -> Void = { _ in }) {
        self.host = host
        self.log = log
        self.onOverview = onOverview
    }

    /// Projects of the open tasks not already under For you, by name.
    var projects: [String] {
        Set(others.map(section)).sorted()
    }

    /// Every project the Board's tasks and agents name, for approvals.
    var knownProjects: [String] {
        Set((open + forYou + review).compactMap(\.project) + agents.compactMap(\.project)).filter { !$0.isEmpty }.sorted()
    }

    /// The open tasks of a project, each child agent's below its parent's
    /// (Board #119), also when the child works in another project.
    func tasks(in project: String) -> [NestedRow<BoardTask>] {
        nestChildren(others.filter { section($0) == project }, id: \.id, parent: \.parentTask)
    }

    /// The project of the task at the top: a child is listed with its parent.
    private func section(_ task: BoardTask) -> String {
        let open = others
        var top = task
        for _ in 0..<open.count {
            guard let parent = top.parentTask.flatMap({ id in open.first { $0.id == id } }) else { break }
            top = parent
        }
        return top.project ?? ""
    }

    private var others: [BoardTask] {
        let mine = Set(forYou.map(\.id) + review.map(\.id))
        return open.filter { !mine.contains($0.id) }
    }

    /// Every task it has, each once: open ones, then closed ones (if read).
    private var known: [BoardTask] {
        var seen = Set<UInt32>()
        return (forYou + review + open + closed).filter { seen.insert($0.id).inserted }
    }

    /// The search field's tasks, newest first (plans/005).
    func search(_ query: String) -> [BoardTask] {
        known.filter {
            BoardSearch.matches(query, id: $0.id, texts: [$0.title, $0.body, $0.project, $0.forWho, $0.status.state,
                                                         $0.status.by, $0.branch] + ($0.needs ?? []))
        }
        .sorted { $0.id > $1.id }
    }

    /// A task's state, if the Board gave it; nil for a closed task while
    /// closed tasks aren't read.
    func state(of id: UInt32) -> String? {
        known.first { $0.id == id }?.status.state
    }

    func title(of id: UInt32) -> String? {
        known.first { $0.id == id }?.title
    }

    /// The tasks `task` comes after that are not closed yet.
    func waitsOn(_ task: BoardTask) -> [UInt32] {
        let open = Set((forYou + review + open).map(\.id))
        return (task.after ?? []).filter(open.contains)
    }

    func setShowClosed(_ on: Bool) async {
        guard on != showClosed else { return }
        showClosed = on
        if !on { closed = [] }
        await refresh()
    }

    #if DEBUG
    /// Answers from a file instead of the Board (`DebugReview`).
    var canned: [BoardReply]?
    /// `--board-usage <file>`: the archive's tokens from a file.
    var cannedUsage: TokenReport?
    #endif

    /// The tokens of the archive's transcripts (Board #451): the Board's
    /// machine is the archive that the Logbook asks too.
    func usage(since: UInt64, task: UInt32?) async throws -> TokenReport {
        #if DEBUG
        if canned != nil { return try cannedUsage ?? { throw BoardError(message: "No --board-usage file") }() }
        #endif
        guard let host = host() else { throw BoardError(message: "Not connected to the Board's machine yet") }
        return try await host.logbookUsage(since: since, task: task)
    }

    func ask(_ op: BoardOp) async throws -> BoardReply {
        #if DEBUG
        if let canned { return try DebugReview.answer(op, from: canned) }
        #endif
        guard let host = host() else { throw BoardError(message: "Not connected to the Board's machine yet") }
        return try await host.board(op)
    }

    func watch() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(10))
        }
    }

    /// The five questions at once (plans/005). Autopilot and the
    /// repositories are apart: their failure leaves the rest.
    func refresh() async {
        let all = showClosed
        async let overviewReply = ask(.overview)
        async let listReply = ask(.list(all: all))
        async let inboxReply = ask(.inbox(peek: true))
        async let autopilotReply = result(.autopilot)
        async let reposReply = result(.repos)
        do {
            let overview = try await overviewReply
            let tasks = try await listReply.tasks ?? []
            let inbox = try await inboxReply
            forYou = overview.forYou ?? []
            later = overview.later ?? []
            agents = overview.agents ?? []
            // With closed ones (`all`), etd lists those that wait for a date too.
            open = tasks.filter { !$0.status.closed && $0.waitsUntil == nil }
            closed = all ? tasks.filter(\.status.closed).sorted { $0.updated > $1.updated } : []
            self.inbox = inbox.messages ?? []
            review = overview.review ?? []
            confirms = overview.confirms ?? []
            error = nil
            onOverview(overview)
        } catch {
            show(error, "refresh")
        }
        var notes: [String] = []
        // An etd without Autopilot (or repos, before 0.0.40) refuses the op:
        // no card, no note. Once it answered, a failure keeps the card.
        switch await autopilotReply {
        case .success(let reply): autopilot = reply
        case .failure(let error):
            if autopilot != nil { notes.append("Autopilot didn't answer: \(Self.text(error))") }
        }
        switch await reposReply {
        case .success(let reply): repos = reply.repos ?? []
        case .failure(let error):
            if !repos.isEmpty { notes.append("The repositories didn't answer: \(Self.text(error))") }
        }
        sideErrors = notes
        loaded = true
    }

    private func result(_ op: BoardOp) async -> Result<BoardReply, any Error> {
        do {
            return .success(try await ask(op))
        } catch {
            log("Board: \(op.json.prefix(40)) failed: \(Self.text(error))")
            return .failure(error)
        }
    }

    /// Runs one change, and the refresh after it, with `busy` as `working`;
    /// nil (and `error` set) if it failed.
    @discardableResult
    func run(_ op: BoardOp, _ what: String, busy: String? = nil) async -> BoardReply? {
        await self.busy(busy ?? "Saving") {
            do {
                let reply = try await ask(op)
                error = nil
                await refresh()
                return reply
            } catch {
                show(error, what)
                return nil
            }
        }
    }

    /// `body` with `what` as `working`; one inside another keeps the outer words.
    func busy<T>(_ what: String, _ body: () async -> T) async -> T {
        let outer = working == nil
        if outer { working = (what, .now) }
        defer { if outer { working = nil } }
        return await body()
    }

    /// One change to task `id`; false (and `error` set) if it failed.
    @discardableResult
    func change(_ id: UInt32, _ change: BoardChange) async -> Bool {
        await run(.change(id, change), "change #\(id)", busy: change.busy(id)) != nil
    }

    /// Later (Board #450): blocked until `until`, then open again.
    @discardableResult
    func later(_ id: UInt32, until: UInt64) async -> Bool {
        let done = await change(id, .later(why: "", until: until))
        if !done, let error { self.error = Later.error(error) }
        return done
    }

    /// The owner's tap is the go-ahead to wake an idle agent (D3), so every
    /// message from the app asks etd to wake it.
    @discardableResult
    func tell(to: BoardWho, task: UInt32?, text: String) async -> Bool {
        guard let reply = await run(.tell(to: to, task: task, text: text, wake: true), "message to \(to)", busy: "Sending to \(to)") else { return false }
        notice = reply.wake.flatMap { $0.isEmpty ? nil : $0 } ?? "Sent to \(to)"
        return true
    }

    /// One new agent on `machine` for the tasks `ids`, in that order (more
    /// than one: Board #220); returns its manymux session.
    func start(_ ids: [UInt32], on machine: String) async -> (machine: String, session: String)? {
        guard let id = ids.first else { return nil }
        let with = Array(ids.dropFirst())
        guard let reply = await run(.start(id, on: machine, with: with), "start \(idsText(ids))", busy: "Starting \(idsText(ids)) on \(machine)") else { return nil }
        if let waits = reply.task?.status.waits {
            notice = "\(machine) is off: #\(id) \(waits)"
            return nil
        }
        guard let machine = reply.machine, let session = reply.session else { return nil }
        log("Board: started \(idsText(ids)) on \(machine) (\(session))")
        if (reply.with ?? []) != with {
            // An etd older than lists started the first one only.
            error = "Only #\(id) started: the Board's etd is older than one agent for several tasks. Update etd on the Board's machine."
        }
        return (machine, session)
    }

    /// A new agent on the checkout's machine brings it level with origin;
    /// returns its manymux session.
    func fix(_ checkout: BoardCheckout) async -> (machine: String, session: String)? {
        let busy = "Starting an agent on \(checkout.machine)"
        guard let reply = await run(.reposFix(repo: checkout.name, machine: checkout.machine), "fix \(checkout.id)", busy: busy) else { return nil }
        if let task = reply.task, let waits = task.status.waits {
            notice = "\(checkout.machine) is off: #\(task.id) \(waits)"
            return nil
        }
        guard let machine = reply.machine, let session = reply.session else { return nil }
        log("Board: an agent brings \(checkout.id) level (\(session))")
        return (machine, session)
    }

    /// A new task; then its Autopilot switch and Priority, which `add`
    /// does not carry.
    @discardableResult
    func add(_ task: NewBoardTask) async -> Bool {
        await busy("Adding the task") {
            let op = BoardOp.add(title: task.title, body: task.body, forWho: task.forWho, project: task.project, needs: task.needs)
            guard let reply = await run(op, "new task") else { return false }
            guard let id = reply.task?.id else { return true }
            if task.auto { await change(id, .auto(true)) }
            if task.priority { await change(id, .priority(true)) }
            return true
        }
    }

    /// Confirm or Deny a change a shell asked for. An unknown, answered or
    /// expired id is an error; the list is stale then too, so it refreshes
    /// either way.
    func confirm(_ confirm: BoardConfirm, yes: Bool) async {
        let id = confirm.id
        guard confirming.insert(id).inserted else { return }
        defer { confirming.remove(id) }
        do {
            let reply = try await ask(confirm.answer(yes: yes))
            log("Board: \(yes ? "confirmed" : "denied") #\(id): \(reply.reply)")
            await refresh()
            notice = yes ? (reply.wake.flatMap { $0.isEmpty ? nil : $0 } ?? "Confirmed") : "Denied"
        } catch {
            await refresh()
            show(error, yes ? "confirm #\(id)" : "deny #\(id)")
        }
    }

    func setAutopilot(_ on: Bool) async {
        await run(.autopilotSet(on: on), on ? "Autopilot on" : "Autopilot off", busy: on ? "Turning Autopilot on" : "Turning Autopilot off")
    }

    /// The model of Autopilot's agents (etd Board #460); empty: each machine's default.
    @discardableResult
    func setModel(_ model: String) async -> Bool {
        await run(.autopilotModel(model), "Autopilot's model", busy: "Saving the model") != nil
    }

    /// Slots and usage limits of `machines` (etd Board #287, #460); nil:
    /// that one stays as it is.
    @discardableResult
    func setMachines(_ machines: [String], slots: Int?, limits: AutopilotLimits?) async -> Bool {
        let ops = machines.flatMap { machine -> [(BoardOp, String)] in
            var ops: [(BoardOp, String)] = []
            if let slots { ops.append((.slots(machine: machine, slots: slots), "slots of \(machine)")) }
            if let limits {
                ops.append((.autopilotLimits(machine: machine, fiveHour: limits.fiveHour, weekly: limits.weekly), "limits of \(machine)"))
            }
            return ops
        }
        return await runAll(ops, busy: machines.count == 1 ? "Saving \(machines[0])" : "Saving \(machines.count) machines")
    }

    /// A standing approval for each of `projects` (Board #462).
    @discardableResult
    func allow(projects: [String], perDay: Int, until: Date?, on: [String]) async -> Bool {
        let until = until.map { UInt64($0.timeIntervalSince1970) }
        let ops = projects.map { (BoardOp.allow(project: $0, forWho: nil, perDay: perDay, until: until, on: on), "approval for \($0)") }
        return await runAll(ops, busy: projects.count == 1 ? "Allowing \(projects[0])" : "Allowing \(projects.count) projects")
    }

    @discardableResult
    func revoke(_ ids: [UInt32]) async -> Bool {
        let ops = ids.map { (BoardOp.revoke($0), "revoke approval #\($0)") }
        return await runAll(ops, busy: ids.count == 1 ? "Revoking" : "Revoking \(ids.count) approvals")
    }

    /// Changes one after the other, then one refresh; false (and `error`
    /// set) at the first that failed, and the rest are not sent.
    private func runAll(_ ops: [(BoardOp, String)], busy: String) async -> Bool {
        await self.busy(busy) {
            var failed: (error: any Error, what: String)?
            for (op, what) in ops {
                do {
                    _ = try await ask(op)
                } catch {
                    failed = (error, what)
                    break
                }
            }
            await refresh()
            if let failed {
                show(failed.error, failed.what)
                return false
            }
            error = nil
            return true
        }
    }

    func markRead() async {
        await run(.inbox(peek: false), "mark read", busy: "Marking read")
    }

    private func show(_ error: Error, _ what: String) {
        let text = Self.text(error)
        log("Board: \(what) failed: \(text)")
        self.error = text
    }

    private static func text(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}

private extension BoardChange {
    /// The spinner's words while it is on its way.
    func busy(_ id: UInt32) -> String {
        switch self {
        case .done: "Marking #\(id) done"
        case .drop: "Dropping #\(id)"
        case .reopen: "Reopening #\(id)"
        case .give(let to): "Giving #\(id) to \(to)"
        case .note: "Adding the note to #\(id)"
        case .accept: "Accepting #\(id)"
        case .revise: "Sending the revision of #\(id)"
        case .auto, .priority: "Saving #\(id)"
        case .later: "Moving #\(id) to later"

        }
    }
}

/// What the New task sheet gives.
struct NewBoardTask {
    var title: String
    var body: String
    var forWho: BoardWho
    var project: String?
    var needs: [String]
    var auto: Bool
    var priority: Bool
}

// MARK: - Task page

/// A task's changes page (`ChangesPage`), above its task page.
struct TaskChanges: Hashable {
    var id: UInt32
}

/// A Revise typed in a push that could not be sent (Board #214): the task
/// page's reply field starts with it, until a reply from that page is sent.
enum KeptReply {
    private static let key = "board.keptReplies"

    static func keep(_ text: String, task: UInt32) {
        var kept = all
        // A second failed Revise goes after the first.
        kept[String(task)] = kept[String(task)].map { $0 + "\n\n" + text } ?? text
        UserDefaults.standard.set(kept, forKey: key)
    }

    static func text(task: UInt32) -> String? { all[String(task)] }

    /// The changes page's draft, as it was left (Board #350); empty clears it.
    static func set(_ text: String, task: UInt32) {
        guard !ReplyDraft.outgoing(text).isEmpty else { return clear(task: task) }
        var kept = all
        kept[String(task)] = text
        UserDefaults.standard.set(kept, forKey: key)
    }

    static func clear(task: UInt32) {
        var kept = all
        guard kept.removeValue(forKey: String(task)) != nil else { return }
        UserDefaults.standard.set(kept, forKey: key)
    }

    private static var all: [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }
}

extension BoardTask {
    /// An agent's question with choices to tap (Board #447).
    var asks: Bool {
        BoardQuestion.asks(forWho: forWho, state: status.state, choices: choices)
            || BoardQuestion.asks(forWho: forWho, state: status.state, questions: questions?.count ?? 0)
    }

    /// The text without the lines that etd adds for an older app.
    var askText: String {
        let body = body ?? ""
        if let questions, !questions.isEmpty { return BoardQuestion.text(body, questions: questions.map { ($0.text, $0.choices) }) }
        return BoardQuestion.text(body, choices: choices ?? [])
    }
}

/// An agent's question: its choices, under its row and on its page. A tap is
/// the owner's done with that choice as its note, which etd sends to the
/// agent; on a second device the same tap then finds it done.
private struct BoardChoices: View {
    let task: BoardTask
    let board: BoardModel
    var answered: () async -> Void = {}
    @State private var sending = false

    var body: some View {
        if let questions = task.questions, !questions.isEmpty {
            // Several at once (Board #455): Send answers them all.
            QuestionsForm(questions: questions) { answer in
                send(answer, said: "Answered #\(task.id)")
            } trailing: {
                EmptyView()
            }
            .disabled(sending)
        } else {
            let choices = BoardQuestion.ordered(task.choices ?? [])
            ChoiceButtons(choices: choices, label: BoardQuestion.label, main: { BoardQuestion.recommended(choices[$0]) }) { i in
                send(choices[i], said: "Answered #\(task.id): \(BoardQuestion.label(choices[i]))")
            } trailing: {
                EmptyView()
            }
            .disabled(sending)
        }
    }

    private func send(_ note: String, said: String) {
        sending = true
        Task {
            if await board.change(task.id, .done(note: note)) {
                board.notice = said
            }
            await answered()
            sending = false
        }
    }
}

private struct TaskPage: View {
    let board: BoardModel
    let id: UInt32
    let machines: [String]
    /// `fresh`: just started, so list it first.
    let openSession: (_ machine: String, _ name: String, _ fresh: Bool) -> Void
    let openLogbook: ((_ machine: String, _ name: String) -> Void)?
    @State private var task: BoardTask?
    @State private var messages: [BoardMessage] = []
    @State private var children: [BoardChild] = []
    /// A delivery on a branch: its changes from main, for the Changes row.
    @State private var changes: BoardChanges?
    @State private var reply = ""
    @State private var sending = false
    /// Later → A date… (Board #450).
    @State private var pickingDate = false
    /// The tokens of its sessions (Board #451); nil: none, or not known.
    @State private var spent: TokenReport?

    var body: some View {
        List {
            if let error = board.error {
                Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
            }
            if let task {
                Section {
                    Text(task.title).font(.headline).textSelection(.enabled)
                    Text(statusLine(task)).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                    if let spent, spent.replies > 0 {
                        Label(TokenText.task(input: spent.total.input, cached: spent.total.cached, output: spent.total.output), systemImage: "gauge.with.dots.needle.33percent")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            .accessibilityHint("The tokens of its sessions task-\(id), from the Logbook's archive")
                    }
                    if let until = task.waitsUntil {
                        HStack {
                            Label("Back \(Later.text(Date(timeIntervalSince1970: TimeInterval(until)), now: Date(), calendar: .current))",
                                  systemImage: "clock")
                            Spacer()
                            Button("Open now") { act(.reopen) }.buttonStyle(.borderless)
                        }
                        .font(.subheadline)
                    }
                    if let by = task.status.by, let agent = AppRoute.agent(by) {
                        agentMenu(by, machine: agent.machine, session: agent.session, live: !task.status.closed)
                    }
                    if !task.askText.isEmpty {
                        BoardText(text: task.askText)
                    }
                    if task.asks {
                        BoardChoices(task: task, board: board) { await load() }
                    }
                    ForEach(task.refs ?? [], id: \.self) { ref in
                        Text(ref).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    if let branch = task.branch, !branch.isEmpty {
                        Label(branch, systemImage: "arrow.triangle.branch").font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                if let parent = task.parent {
                    Section("Child of") {
                        if let id = parent.task {
                            NavigationLink(value: id) { Text("#\(id) · \(parent.by)") }
                        } else {
                            Text(parent.by)
                        }
                        if parent.ended == true {
                            Text("That agent ended first, so this one comes to you.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let after = task.after, !after.isEmpty {
                    Section("Depends on") {
                        ForEach(after, id: \.self) { dep in
                            NavigationLink(value: dep) { dependency(dep) }
                        }
                    }
                }
                if let budget = task.budget {
                    BudgetSection(budget: budget)
                }
                if !children.isEmpty {
                    Section("Child agents") {
                        ForEach(children) { child in
                            NavigationLink(value: child.id) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("#\(child.id) \(child.title)").lineLimit(2)
                                    Text(child.state).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if let waits = task.status.waits {
                    Section {
                        Label(waits, systemImage: "moon.zzz")
                        Button("Cancel", systemImage: "xmark.circle", role: .destructive) { act(.reopen) }
                    } footer: {
                        Text("Waiting since \(boardAgo(task.status.since ?? task.updated)). After 24 hours the task is open again. Start below chooses another machine.")
                    }
                }
                if task.status.state == "review" || (task.status.closed && task.delivery != nil) {
                    Section("Delivered") {
                        if task.hasChanges {
                            NavigationLink(value: TaskChanges(id: id)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Changes and checks", systemImage: "plus.forwardslash.minus")
                                    if let changes {
                                        Text("\(changes.sizeLine) · \(changes.checksLine)").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        if let text = task.status.delivery, !text.isEmpty {
                            BoardText(text: text)
                        } else if let summary = task.delivery?.summary, !summary.isEmpty {
                            BoardText(text: summary)
                        }
                        if let accepted = task.accepted {
                            Label("You accepted\(accepted.tip.isEmpty ? "" : " \(shortHash(accepted.tip))") \(boardAgo(accepted.at))", systemImage: "checkmark.seal")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if task.status.state == "done" {
                            Label("Done without your Accept: a done is no review", systemImage: "seal")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if task.parentWaits, let parent = task.parent {
                            Text("This answer is for \(parent.by), not for your review. You need to do nothing.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if task.status.state == "review" {
                            Text("Accept marks it done\(task.branch.map { $0.isEmpty ? "" : " and merges \($0)" } ?? ""). Revise sends your reply below to the same agent.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if board.autopilot != nil, !task.status.closed {
                    Section {
                        Toggle("Autopilot may run it", isOn: Binding(get: { task.auto ?? false }, set: { act(.auto($0)) }))
                        Toggle("Priority", isOn: Binding(get: { task.priority ?? false }, set: { act(.priority($0)) }))
                    } footer: {
                        // etd #257: Autopilot takes only tasks for anyone.
                        if !BoardRules.autopilotMayStart(forWho: task.forWho) {
                            Text("Autopilot starts only tasks for anyone. This one is for \(task.forWho): Give to → Anyone, and Autopilot can take it.")
                        }
                    }
                }
                Section("Thread") {
                    let lines = thread(task)
                    if lines.isEmpty { Text("No notes or messages yet").foregroundStyle(.secondary) }
                    ForEach(lines, id: \.self) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(line.by) · \(boardAgo(line.at))").font(.caption).foregroundStyle(.secondary)
                            BoardText(text: line.text)
                        }
                    }
                }
                Section {
                    TextField(task.agent.map { "Reply to \($0)" } ?? "Add a note", text: $reply, axis: .vertical)
                        .lineLimit(1...6)
                    Button(task.agent == nil ? "Add note" : "Send", systemImage: "paperplane") { send(task) }
                        .disabled(ReplyDraft.outgoing(reply).isEmpty || sending || board.working != nil)
                }
            } else {
                Text("Loading…").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("#\(id)")
        .boardInlineTitle()
        .toolbar {
            if let task {
                ToolbarItem(placement: .primaryAction) {
                    Button("Copy task", systemImage: "doc.on.doc") { Clipboard.copy(copyText(task)) }
                }
                ToolbarItemGroup(placement: .boardActions) {
                    let busy = board.working != nil
                    if task.status.closed {
                        Button("Reopen", systemImage: "arrow.uturn.backward") { act(.reopen) }
                            .disabled(busy)
                    } else if task.status.state == "review" {
                        // A child's answer is its parent's to take, not yours.
                        if BoardRules.canReview(state: task.status.state, parentWaits: task.parentWaits) {
                            Button("Accept", systemImage: "checkmark.seal") { act(.accept(tip: task.status.tip)) }
                                .disabled(busy)
                            Spacer()
                            Button("Revise", systemImage: "arrow.uturn.left.circle") { sendReply { await board.change(id, .revise($0, tip: nil)) } }
                                .disabled(ReplyDraft.outgoing(reply).isEmpty || sending || busy)
                        }
                    } else {
                        if !task.status.held {
                            Menu("Start", systemImage: "play.circle") {
                                Section("Start an agent on") {
                                    ForEach(machines, id: \.self) { machine in
                                        Button(machine) { start(on: machine) }
                                    }
                                }
                            }
                            .disabled(busy)
                            Spacer()
                        }
                        Button("Done", systemImage: "checkmark.circle") { sendReply { await board.change(id, .done(note: $0)) } }
                            .disabled(sending || busy)
                        Spacer()
                        if task.forWho == "you", !task.status.held {
                            Menu("Later", systemImage: "clock") {
                                LaterButtons { until in later(until) } pickDate: { pickingDate = true }
                            }
                            .disabled(busy)
                            Spacer()
                        }
                        Menu("Give to", systemImage: "arrowshape.turn.up.right") {
                            Button("Anyone") { act(.give(to: "anyone")) }
                            Button("You") { act(.give(to: "you")) }
                            ForEach(board.agents) { agent in
                                Button(agent.name) { act(.give(to: agent.name)) }
                            }
                        }
                        .disabled(busy)
                        Spacer()
                        Button("Drop", systemImage: "trash", role: .destructive) { sendReply { await board.change(id, .drop(note: $0)) } }
                            .disabled(sending || busy)
                    }
                }
            }
        }
        .sheet(isPresented: $pickingDate) {
            if let task { LaterDateSheet(task: task) { until in later(until) } }
        }
        .task {
            if reply.isEmpty, let kept = KeptReply.text(task: id) { reply = kept }
            await load()
        }
        .refreshable { await load() }
    }

    private func later(_ until: UInt64) {
        Task {
            await board.later(id, until: until)
            await load()
        }
    }


    private func load() async {
        if let reply = try? await board.ask(.show(id)) {
            task = reply.task
            messages = reply.messages ?? []
            children = reply.children ?? []
            // Since #405 etd also answers for a done task and for work on main.
            if let task = reply.task, task.status.state == "review" || task.status.closed, task.hasChanges {
                changes = (try? await board.ask(.changes(id, since: nil)))?.changes
            }
            // An archive up to etd 0.0.52 does not know it: no line.
            spent = try? await board.usage(since: 0, task: id)
        } else if task == nil {
            board.error = "Couldn't load task #\(id)"
        }
    }

    private func act(_ change: BoardChange) {
        Task {
            await board.change(id, change)
            await load()
        }
    }

    private func start(on machine: String) {
        Task {
            await board.busy("Starting #\(id) on \(machine)") {
                guard let started = await board.start([id], on: machine) else {
                    await load()
                    return
                }
                await load()
                // etd makes the manymux session after it answers.
                try? await Task.sleep(for: .seconds(2))
                openSession(started.machine, started.session, true)
            }
        }
    }

    /// "#3 Log in" with whether it is done; a closed task the Board didn't
    /// list (Show closed is off) is just closed.
    private func dependency(_ id: UInt32) -> some View {
        let state = board.state(of: id)
        let icon = switch state {
        case nil, "done": "checkmark.circle.fill"
        case "dropped": "xmark.circle"
        default: "circle"
        }
        return VStack(alignment: .leading, spacing: 2) {
            Label("#\(id)" + (board.title(of: id).map { " \($0)" } ?? ""), systemImage: icon).lineLimit(2)
            Text(state ?? "closed").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The agent that has (or had) the task: its terminal, its transcript.
    private func agentMenu(_ by: String, machine: String, session: String, live: Bool) -> some View {
        Menu {
            if live {
                Button("Open Session", systemImage: "terminal") { openSession(machine, session, false) }
            }
            if let openLogbook {
                Button("Open in Logbook", systemImage: "book.pages") { openLogbook(machine, session) }
            }
            Button("Copy name", systemImage: "doc.on.doc") { Clipboard.copy(by) }
        } label: {
            Label(by, systemImage: "person.crop.circle").font(.subheadline)
        }
    }

    private func send(_ task: BoardTask) {
        sendReply { text in
            if let agent = task.agent {
                await board.tell(to: agent, task: id, text: text)
            } else {
                await board.change(id, .note(text))
            }
        }
    }

    /// Sends the reply field with `request`. The field keeps its text until
    /// etd took it, so a send that fails loses nothing (Board #175).
    private func sendReply(_ request: @escaping (String) async -> Bool) {
        let field = reply
        sending = true
        Task {
            let ok = await request(ReplyDraft.outgoing(field))
            if ok { KeptReply.clear(task: id) }
            reply = ReplyDraft.after(sending: field, ok: ok, now: reply)
            await load()
            sending = false
        }
    }

    /// The whole task as text: title, status, body, refs, thread.
    private func copyText(_ task: BoardTask) -> String {
        var parts = ["#\(task.id) \(task.title)", statusLine(task)]
        if let body = task.body, !body.isEmpty { parts.append(body) }
        if let refs = task.refs, !refs.isEmpty { parts.append(refs.joined(separator: "\n")) }
        if let delivery = task.status.delivery, !delivery.isEmpty { parts.append("Delivered:\n" + delivery) }
        parts += thread(task).map { "\($0.by) · \(boardAgo($0.at)):\n\($0.text)" }
        return parts.joined(separator: "\n\n")
    }

    private func statusLine(_ task: BoardTask) -> String {
        var parts = [task.status.state]
        if let by = task.status.by { parts.append("by \(by)") }
        if let why = task.status.why { parts.append(why) }
        parts.append("for \(task.forWho)")
        if let project = task.project, !project.isEmpty { parts.append(project) }
        if let needs = task.needs, !needs.isEmpty { parts.append("needs " + needs.joined(separator: ", ")) }
        parts.append("from \(task.saidBy), \(boardAgo(task.created))")
        return parts.joined(separator: " · ")
    }

    private struct Line: Hashable {
        var by: String
        var at: UInt64
        var text: String
    }

    /// Notes and messages, oldest first.
    private func thread(_ task: BoardTask) -> [Line] {
        let notes = (task.notes ?? []).map { Line(by: $0.saidBy, at: $0.at, text: $0.text) }
        let said = messages.map { Line(by: "\($0.saidBy) → \($0.to)", at: $0.at, text: $0.text) }
        return (notes + said).sorted { $0.at < $1.at }
    }
}

/// An Autopilot task's budget: tool calls and time, each of its limit.
private struct BudgetSection: View {
    let budget: BoardBudget

    var body: some View {
        Section("Budget") {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let meter = BudgetMeter(calls: budget.calls, limitCalls: budget.limitCalls, limitSecs: budget.limitSecs,
                                        started: budget.started, now: context.date)
                VStack(alignment: .leading, spacing: 8) {
                    if meter.unlimited {
                        Text("Unlimited: a child agent's").font(.caption).foregroundStyle(.secondary)
                    }
                    gauge(meter.callsText, meter.callsFraction)
                    gauge(meter.timeText, meter.timeFraction)
                    // Board #460: the model Autopilot started it with.
                    if let model = budget.model, !model.isEmpty {
                        Text("Model: \(model)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
    }

    @ViewBuilder private func gauge(_ text: String, _ fraction: Double?) -> some View {
        if let fraction {
            ProgressView(value: min(fraction, 1)) { Text(text).font(.caption).monospacedDigit() }
                .tint(fraction >= 1 ? .red : fraction >= 0.8 ? .orange : .accentColor)
        } else {
            Text(text).font(.caption).monospacedDigit()
        }
    }
}

/// A change on its way: a spinner, its words and the seconds so far, in the
/// notice's place (Board #461). Shown after a quarter second, so a quick
/// change does not flash it.
private struct BoardWorking: View {
    let what: String
    let since: Date
    @State private var shown = false

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(since)))
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(seconds >= 1 ? "\(what)… \(seconds) s" : "\(what)…").monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            // Over a task page's bottom bar, whose buttons wait meanwhile.
            #if os(iOS)
            .padding(.bottom, 76)
            #else
            .padding(.bottom, 16)
            #endif
            .accessibilityElement(children: .combine)
        }
        .opacity(shown ? 1 : 0)
        .task(id: since) {
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.easeOut(duration: 0.15)) { shown = true }
        }
    }
}

// MARK: - Autopilot (PLAN-autopilot)

private struct AutopilotCard: View {
    let autopilot: BoardReply

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Autopilot", systemImage: "bolt.horizontal.circle")
                    .font(.headline)
                    .foregroundStyle(autopilot.on == true ? Color.green : Color.secondary)
                Spacer()
                Text(autopilot.on == true ? "On" : "Off").foregroundStyle(.secondary)
            }
            ForEach(autopilot.machines ?? []) { machine in
                Text(machineLine(machine)).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            // Next: #N is a row of its own under the card, a link to the task.
        }
    }
}

/// "trigkey 1/1 · 5h 34/80% · wk 12/70%", or why it waits.
private func machineLine(_ m: AutopilotMachine) -> String {
    let limits = AutopilotLimits(fiveHour: m.fiveHourCeiling, weekly: m.weeklyCeiling) ?? .defaults
    var parts = ["\(m.machine) \(m.running.count)/\(m.slots)"]
    if let five = m.fiveHour { parts.append("5h \(Int(five.used))/\(limits.fiveHour)%") }
    if let week = m.weekly { parts.append("wk \(Int(week.used))/\(limits.weekly)%") }
    if let why = m.why, !why.isEmpty { parts.append(why) }
    return parts.joined(separator: " · ")
}

/// Autopilot's page (Board #462): on or off and its model; each machine's
/// usage against its limits, with Edit (one machine, or all of them); the
/// standing approvals, several allowed or revoked at once.
private struct AutopilotPage: View {
    let board: BoardModel
    /// A running task's page.
    let openTask: (UInt32) -> Void
    @State private var adding = false
    @State private var editing: MachineEdit?
    /// Select on the approvals: those picked to revoke.
    @State private var selecting = false
    @State private var picked: Set<UInt32> = []
    @State private var revoking = false
    /// Model → Other…: the field's alert.
    @State private var typingModel = false
    @State private var typedModel = ""

    /// The Picker's tag for Other….
    private static let otherModel = "\u{0}other"

    private var machines: [AutopilotMachine] { board.autopilot?.machines ?? [] }
    private var approvals: [AutopilotApproval] { board.autopilot?.approvals ?? [] }
    /// The Board's etd sets limits and the model (etd Board #460): its machines
    /// say their limits. With no machine, the change is tried.
    private var settable: Bool { machines.isEmpty || machines.contains { $0.fiveHourCeiling != nil } }

    var body: some View {
        List {
            if let error = board.error {
                Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
            }
            Section {
                Toggle("Autopilot", isOn: Binding(get: { board.autopilot?.on == true }, set: { on in Task { await board.setAutopilot(on) } }))
                modelPicker
            } footer: {
                Text(settable
                     ? "Starts agents on approved tasks while a machine is under its usage limits, below. Deliveries wait for your Accept."
                     : "Starts agents on approved tasks while a machine has used less than 80 % of its 5-hour window and 70 % of its weekly one. Deliveries wait for your Accept. Choosing the model and the limits needs etd newer than 0.0.52 on the Board's machine.")
            }
            Section {
                if machines.isEmpty {
                    Text("No machine has reported its usage yet").foregroundStyle(.secondary)
                }
                ForEach(machines) { machine in
                    AutopilotMachineRow(machine: machine, openTask: openTask, edit: settable ? { open(MachineEdit([machine])) } : nil)
                }
            } header: {
                HStack {
                    Text("Machines")
                    Spacer()
                    if settable, machines.count > 1 {
                        Button("Edit All") { open(MachineEdit(machines)) }.font(.caption).buttonStyle(.borderless)
                    }
                }
            } footer: {
                Text("Autopilot starts nothing on a machine once its Claude login has used the limit of a window (the mark on each bar). It ends no agent that runs.")
            }
            approvalsSection
        }
        .navigationTitle("Autopilot")
        .boardInlineTitle()
        .sheet(item: $editing) { edit in
            AutopilotMachineSheet(edit: edit, error: board.error) { slots, limits in
                await board.setMachines(edit.names, slots: slots, limits: limits)
            }
        }
        .sheet(isPresented: $adding) {
            let offered = AutopilotProjects.offered(known: board.knownProjects, approved: approvals.map(\.project))
            AllowSheet(projects: offered.free, approved: offered.approved, every: approvals.contains { $0.project == "*" },
                       machines: machines.map(\.machine), error: board.error) { projects, perDay, until, on in
                await board.allow(projects: projects, perDay: perDay, until: until, on: on)
            }
        }
        .alert("Model", isPresented: $typingModel) {
            TextField("claude-opus-5-6", text: $typedModel)
                .autocorrectionDisabled()
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #endif
            Button("Save") { Task { await board.setModel(typedModel.trimmingCharacters(in: .whitespaces)) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("An alias for the latest of a family (fable, opus, sonnet, haiku) or a model's full name, as claude --model takes it.")
        }
        .confirmationDialog(picked.count == 1 ? "Revoke 1 approval?" : "Revoke \(picked.count) approvals?", isPresented: $revoking, titleVisibility: .visible) {
            Button("Revoke", role: .destructive) {
                let ids = picked.sorted()
                Task {
                    if await board.revoke(ids) { stopSelecting() }
                }
            }
        } message: {
            Text("Their tasks no longer run on their own. Running agents go on.")
        }
        #if DEBUG
        .task {
            // `--board-autopilot <edit|allow|select>` (DebugBoard), once the page has loaded.
            let args = CommandLine.arguments
            guard let at = args.firstIndex(of: "--board-autopilot"), args.indices.contains(at + 1) else { return }
            try? await Task.sleep(for: .seconds(1))
            switch args[at + 1] {
            case "edit": editing = MachineEdit(machines)
            case "allow": adding = true
            case "select":
                selecting = true
                picked = Set(approvals.prefix(1).map(\.id))
            default: break
            }
        }
        #endif
    }

    private var modelPicker: some View {
        let model = board.autopilot?.model ?? ""
        return Picker("Model", selection: Binding(get: { model }, set: { chosen in
            if chosen == Self.otherModel {
                typedModel = AutopilotModel.presets.contains(model) ? "" : model
                typingModel = true
            } else if chosen != model {
                Task { await board.setModel(chosen) }
            }
        })) {
            ForEach(AutopilotModel.presets, id: \.self) { Text(AutopilotModel.label($0)).tag($0) }
            if !AutopilotModel.presets.contains(model) { Text(model).tag(model) }
            Text("Other…").tag(Self.otherModel)
        }
        .disabled(!settable || board.working != nil)
    }

    @ViewBuilder private var approvalsSection: some View {
        Section {
            if approvals.isEmpty {
                Text("None: only tasks with their Autopilot switch on run").foregroundStyle(.secondary)
            }
            ForEach(approvals) { approval in
                if selecting {
                    pickRow(approval)
                } else {
                    approvalRow(approval)
                        .swipeActions {
                            Button("Revoke", systemImage: "xmark.circle", role: .destructive) { Task { await board.revoke([approval.id]) } }
                        }
                }
            }
            if selecting {
                Button(picked.isEmpty ? "Revoke" : "Revoke \(picked.count)", systemImage: "xmark.circle", role: .destructive) { revoking = true }
                    .disabled(picked.isEmpty || board.working != nil)
            } else {
                Button("Allow Projects…", systemImage: "plus") { board.error = nil; adding = true }
            }
        } header: {
            HStack {
                Text("Standing approvals")
                Spacer()
                if selecting {
                    Button(picked.count == approvals.count ? "None" : "All") {
                        picked = picked.count == approvals.count ? [] : Set(approvals.map(\.id))
                    }
                    .font(.caption).buttonStyle(.borderless)
                    Button("Done") { stopSelecting() }.font(.caption).buttonStyle(.borderless)
                } else if !approvals.isEmpty {
                    Button("Select") { selecting = true }.font(.caption).buttonStyle(.borderless)
                }
            }
        } footer: {
            Text("Tasks in an approved project run without asking, up to the count per day. Other tasks run only with their Autopilot switch on. Either way, only tasks for anyone run.")
        }
    }

    private func approvalRow(_ approval: AutopilotApproval) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // "*" (etd #319): the projects without an approval of their own.
            Text(approval.project == "*" ? "Every other project" : approval.project.isEmpty ? "Every project" : approval.project)
                .font(.headline).textSelection(.enabled)
            Text(approvalLine(approval)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func pickRow(_ approval: AutopilotApproval) -> some View {
        let on = picked.contains(approval.id)
        return Button {
            if on { picked.remove(approval.id) } else { picked.insert(approval.id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .accessibilityLabel(on ? "Picked" : "Not picked")
                approvalRow(approval)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func stopSelecting() {
        selecting = false
        picked = []
    }

    /// The edit sheet, with no error from before it.
    private func open(_ edit: MachineEdit) {
        board.error = nil
        editing = edit
    }

    private func approvalLine(_ a: AutopilotApproval) -> String {
        var parts = ["\(a.usedToday ?? 0) of \(a.perDay) today"]
        if let who = a.forWho { parts.append("for \(who)") }
        if let on = a.on, !on.isEmpty { parts.append("on " + on.joined(separator: ", ")) }
        if let until = a.until {
            parts.append("until \(Date(timeIntervalSince1970: TimeInterval(until)).formatted(date: .abbreviated, time: .omitted))")
        }
        return parts.joined(separator: " · ")
    }
}

/// One machine: what runs there, each window's use against its limit, and
/// why it starts nothing now.
private struct AutopilotMachineRow: View {
    let machine: AutopilotMachine
    let openTask: (UInt32) -> Void
    /// Nil: this etd cannot change its limits.
    let edit: (() -> Void)?

    var body: some View {
        let limits = AutopilotLimits(fiveHour: machine.fiveHourCeiling, weekly: machine.weeklyCeiling) ?? .defaults
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(machine.machine).font(.headline).textSelection(.enabled)
                Text(machine.slots == 0 ? "takes no tasks" : "\(machine.running.count) of \(machine.slots) running")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let edit {
                    Button("Edit", action: edit).buttonStyle(.borderless)
                }
            }
            AutopilotUsageBar(title: "5-hour", usage: machine.fiveHour, limit: limits.fiveHour)
            AutopilotUsageBar(title: "Weekly", usage: machine.weekly, limit: limits.weekly)
            if let until = machine.pausedUntil {
                Text("Paused until \(Date(timeIntervalSince1970: TimeInterval(until)).formatted(date: .omitted, time: .shortened))\(machine.why.map { $0.isEmpty ? "" : ": \($0)" } ?? "")")
                    .font(.caption).foregroundStyle(.orange)
            } else if let why = machine.why, !why.isEmpty {
                Text(why).font(.caption).foregroundStyle(.orange)
            }
            if !machine.running.isEmpty {
                HStack(spacing: 6) {
                    Text("Running")
                    ForEach(machine.running, id: \.self) { id in
                        Button("#\(id)") { openTask(id) }.buttonStyle(.borderless)
                    }
                }
                .font(.caption)
            }
            if let abilities = machine.abilitiesText, !abilities.isEmpty {
                Text(abilities).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
        .copyMenu(machineLine(machine))
    }
}

/// A window's use as a bar, with its limit marked.
private struct AutopilotUsageBar: View {
    let title: String
    let usage: BoardUsage?
    let limit: Int

    var body: some View {
        let used = usage?.used ?? 0
        let level = AutopilotLimits.level(used: used, limit: limit)
        let color: Color = switch level {
        case .under: .green
        case .near: .orange
        case .at: .red
        }
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(title)
                if let resets = usage?.resets {
                    let date = Date(timeIntervalSince1970: TimeInterval(resets))
                    Text("· resets \(date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))").foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(usage == nil ? "no report · limit \(limit) %" : "\(Int(used.rounded())) % used · limit \(limit) %").monospacedDigit()
            }
            .font(.caption)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.2)).frame(height: 6)
                    Capsule().fill(color).frame(width: max(0, width * min(used, 100) / 100), height: 6)
                    Rectangle().fill(Color.primary).frame(width: 2, height: 12)
                        .offset(x: min(max(0, width * Double(limit) / 100 - 1), width - 2))
                }
                .frame(height: 12)
            }
            .frame(height: 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) window")
        .accessibilityValue(usage == nil ? "no report, limit \(limit) percent" : "\(Int(used.rounded())) percent used, limit \(limit) percent")
    }
}

/// The machines the edit sheet sets, and their values when it opened.
private struct MachineEdit: Identifiable {
    var names: [String]
    var slots: Int
    var limits: AutopilotLimits

    /// The first machine's values stand for all of them.
    init(_ machines: [AutopilotMachine]) {
        names = machines.map(\.machine)
        slots = machines.first?.slots ?? 1
        limits = machines.first.flatMap { AutopilotLimits(fiveHour: $0.fiveHourCeiling, weekly: $0.weeklyCeiling) } ?? .defaults
    }

    var id: String { names.joined(separator: ",") }
}

/// Slots and usage limits of one machine, or of all of them. Only what
/// changed is sent.
private struct AutopilotMachineSheet: View {
    let edit: MachineEdit
    /// Why the last change failed: the Board's error, also over this sheet.
    let error: String?
    /// Nil: that one did not change.
    let save: (Int?, AutopilotLimits?) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var slots = 1
    @State private var fiveHour = 80
    @State private var weekly = 70
    @State private var saving = false

    private var limits: AutopilotLimits { AutopilotLimits(fiveHour: fiveHour, weekly: weekly) }
    private var changed: Bool { slots != edit.slots || limits != edit.limits }

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                }
                Section {
                    Stepper(slots == 1 ? "1 agent at a time" : "\(slots) agents at a time", value: $slots, in: 0...8)
                } footer: {
                    Text("0: Autopilot starts nothing here. A window about to reset with much left gives one more.")
                }
                Section {
                    Stepper("5-hour window: \(fiveHour) %", value: $fiveHour, in: AutopilotLimits.range, step: AutopilotLimits.step)
                        .monospacedDigit()
                    Stepper("Weekly window: \(weekly) %", value: $weekly, in: AutopilotLimits.range, step: AutopilotLimits.step)
                        .monospacedDigit()
                    if limits != .defaults {
                        Button("Back to 80 % and 70 %") {
                            fiveHour = AutopilotLimits.defaults.fiveHour
                            weekly = AutopilotLimits.defaults.weekly
                        }
                    }
                } header: {
                    Text("Starts nothing at")
                } footer: {
                    Text("Autopilot starts no agent once the machine's Claude login has used this much of a window. What you run yourself counts too.")
                }
            }
            .navigationTitle(edit.names.count == 1 ? edit.names[0] : "All \(edit.names.count) machines")
            .boardInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            let ok = await save(slots != edit.slots ? slots : nil, limits != edit.limits ? limits : nil)
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(!changed || saving)
                }
            }
            .onAppear {
                slots = edit.slots
                fiveHour = edit.limits.fiveHour
                weekly = edit.limits.weekly
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 320)
        #endif
    }
}

/// Standing approvals for several projects at once (Board #462): each one
/// the Board knows, or typed; how many a day, until when, on which machines.
/// Always for anyone (etd #257). Each project gets an approval of its own.
private struct AllowSheet: View {
    /// Known projects without an approval.
    let projects: [String]
    /// Projects with one: a second would count beside it.
    let approved: [String]
    /// An approval for every other project ("*") exists.
    let every: Bool
    /// Autopilot's machines, for `on`.
    let machines: [String]
    /// As `AutopilotMachineSheet.error`.
    let error: String?
    let allow: ([String], Int, Date?, [String]) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String> = []
    /// Projects the Board has no task of yet, by commas or spaces.
    @State private var typed = ""
    @State private var everyOther = false
    @State private var perDay = 6
    @State private var hasEnd = true
    @State private var until = Date.now.addingTimeInterval(7 * 86400)
    @State private var on: Set<String> = []
    @State private var saving = false

    private var chosen: [String] {
        let words = typed.split { $0 == "," || $0.isWhitespace }.map(String.init)
        var all = picked.filter(projects.contains).sorted()
        for word in words where !all.contains(word) && !approved.contains(word) { all.append(word) }
        return everyOther ? all + ["*"] : all
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                }
                Section {
                    if projects.isEmpty {
                        Text("Every project the Board knows has an approval").foregroundStyle(.secondary)
                    }
                    ForEach(projects, id: \.self) { project in
                        Toggle(project, isOn: Binding(get: { picked.contains(project) },
                                                      set: { if $0 { picked.insert(project) } else { picked.remove(project) } }))
                    }
                    TextField("Other projects, as their folders' names", text: $typed)
                        .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                } header: {
                    HStack {
                        Text("Projects")
                        Spacer()
                        if projects.count > 1 {
                            Button(picked.count == projects.count ? "None" : "All") {
                                picked = picked.count == projects.count ? [] : Set(projects)
                            }
                            .font(.caption).buttonStyle(.borderless)
                        }
                    }
                } footer: {
                    Text("Only tasks for anyone run. A task for you or for an agent stays where it is, also with its Autopilot switch on.")
                }
                if !every {
                    Section {
                        Toggle("Every other project", isOn: $everyOther)
                    } footer: {
                        Text("Each project that has no approval of its own, \(perDay) a day in all.")
                    }
                }
                if !approved.isEmpty {
                    Section {
                        ForEach(approved, id: \.self) { Text($0).foregroundStyle(.secondary) }
                    } header: {
                        Text("Approved already")
                    } footer: {
                        Text("To change one, revoke it first.")
                    }
                }
                Section {
                    Stepper("\(perDay) tasks a day", value: $perDay, in: 1...50)
                    Toggle("Ends", isOn: $hasEnd)
                    if hasEnd {
                        DatePicker("Until", selection: $until, in: Date.now..., displayedComponents: .date)
                    }
                } footer: {
                    Text(chosen.count > 1 ? "For each project apart." : "")
                }
                if !machines.isEmpty {
                    Section {
                        ForEach(machines, id: \.self) { machine in
                            Toggle(machine, isOn: Binding(get: { on.contains(machine) },
                                                          set: { if $0 { on.insert(machine) } else { on.remove(machine) } }))
                        }
                    } header: {
                        Text("Machines")
                    } footer: {
                        Text(on.isEmpty ? "Any machine. Pick some to keep the tasks on them (a project that needs Xcode: the Mac)." : "Only on the machines picked.")
                    }
                }
            }
            .navigationTitle("Allow projects")
            .boardInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.count > 1 ? "Allow \(chosen.count)" : "Allow") {
                        saving = true
                        Task {
                            if await allow(chosen, perDay, hasEnd ? until : nil, on.sorted()) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(chosen.isEmpty || saving)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 480)
        #endif
    }
}

// MARK: - Repositories

/// The checkouts that are not level with origin, and how many repositories
/// are. etd moves a clean checkout forward by itself, so a row here has work
/// in it that only a person or an agent can sort out.
private struct ReposSection: View {
    let board: BoardModel
    let openSession: (String, String) -> Void

    var body: some View {
        let apart = board.repos.flatMap { repo in repo.checkouts.filter { !$0.level && !$0.blind } }
        let level = board.repos.filter { $0.checkouts.allSatisfy(\.level) }.map(\.name)
        Section("Repositories") {
            ForEach(blind, id: \.first?.id) { checkouts in
                BlindRow(checkouts: checkouts).copyMenu(checkouts.map(copyText).joined(separator: "\n"))
            }
            ForEach(apart) { checkout in
                if let task = checkout.task {
                    NavigationLink(value: task) { CheckoutRow(checkout: checkout) }.copyMenu(copyText(checkout))
                } else {
                    CheckoutRow(checkout: checkout) { await fix(checkout) }.copyMenu(copyText(checkout))
                }
            }
            if !level.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Label("\(level.count) level on every machine", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    Text(level.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
                .copyMenu(level.joined(separator: "\n"))
            }
        }
    }

    /// The checkouts that cannot ask origin: together those of one machine
    /// with one reason (no login, for example).
    private var blind: [[BoardCheckout]] {
        let all = board.repos.flatMap(\.checkouts).filter(\.blind)
        return Dictionary(grouping: all) { "\($0.machine)\n\($0.text)\n\($0.why ?? "")" }.sorted { $0.key < $1.key }.map(\.value)
    }

    private func fix(_ checkout: BoardCheckout) async {
        guard let started = await board.fix(checkout) else { return }
        // etd makes the manymux session after it answers.
        try? await Task.sleep(for: .seconds(2))
        openSession(started.machine, started.session)
    }

    private func copyText(_ c: BoardCheckout) -> String {
        "\(c.machine) ~/\(c.name): \(c.text)" + (c.why.map { " (\($0))" } ?? "")
    }
}

/// A machine that cannot ask origin: one row for all its repositories. An
/// agent cannot log in there, so there is no Fix.
private struct BlindRow: View {
    let checkouts: [BoardCheckout]

    var body: some View {
        if let first = checkouts.first {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange).font(.subheadline)
                    Text(checkouts.count == 1 ? first.name : "\(checkouts.count) repositories")
                    Spacer()
                    Text(first.machine).font(.caption).foregroundStyle(.secondary)
                }
                Text(first.text).font(.subheadline)
                if let why = first.why, !why.isEmpty {
                    Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                if checkouts.count > 1 {
                    Text(checkouts.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
    }
}

/// One checkout: what differs from origin, since when, who is at it, Fix.
private struct CheckoutRow: View {
    let checkout: BoardCheckout
    var fix: (() async -> Void)?
    @State private var starting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: symbol).foregroundStyle(color).font(.subheadline)
                Text(checkout.name)
                Spacer()
                Text(checkout.machine).font(.caption).foregroundStyle(.secondary)
            }
            Text(checkout.text).font(.subheadline)
            if let why = checkout.why, !why.isEmpty {
                Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            HStack {
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if checkout.fix, let fix {
                    Button("Fix with an agent", systemImage: "wrench.and.screwdriver") {
                        starting = true
                        Task {
                            await fix()
                            starting = false
                        }
                    }
                    // Bordered: it takes its own taps, not the whole row's.
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(starting)
                }
            }
        }
        // Else the line between two rows starts at the button's text.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    /// "for 2h · mac-mini/claude at work there".
    private var detail: String {
        var parts: [String] = []
        let ago = boardAgo(checkout.since)
        if checkout.since > 0, ago.hasSuffix(" ago") { parts.append("for \(ago.dropLast(4))") }
        // A machine that is off or asleep: the row is that old.
        if Date.now.timeIntervalSince1970 - Double(checkout.seen) > 900 { parts.append("seen \(boardAgo(checkout.seen))") }
        if let agents = checkout.agents, !agents.isEmpty { parts.append("\(agents.joined(separator: ", ")) at work there") }
        if let task = checkout.task { parts.append("#\(task) brings it level") }
        return parts.joined(separator: " · ")
    }

    private var symbol: String {
        switch checkout.state {
        case "split": "arrow.triangle.branch"
        case "unpushed": "arrow.up.circle"
        case "behind": "arrow.down.circle"
        case "changed": "pencil.circle"
        default: "questionmark.circle"
        }
    }

    private var color: Color {
        switch checkout.state {
        case "split": .red
        case "behind": .secondary
        default: .orange
        }
    }
}

// MARK: - Rows

/// A change a shell asked for: what, its whole text, how long ago, Deny and
/// Confirm.
private struct ConfirmRow: View {
    let confirm: BoardConfirm
    /// An answer to it is on its way (a tap or a swipe).
    let busy: Bool
    let answer: (Bool) async -> Void
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(confirm.what).fixedSize(horizontal: false, vertical: true)
            if let text = confirm.text, !text.isEmpty { ConfirmText(text: text) }
            HStack {
                Text("asked \(boardAgo(confirm.asked))").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Deny", systemImage: "xmark") { send(false) }.tint(.red)
                Button("Confirm", systemImage: "checkmark") { send(true) }.tint(.green)
            }
            // Bordered: each button takes its own taps, not the whole row's.
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(sending || busy)
        }
    }

    private func send(_ yes: Bool) {
        sending = true
        Task {
            await answer(yes)
            sending = false
        }
    }
}

private struct TaskRow: View {
    let task: BoardTask
    /// Below its parent's task: 1, below another child's: 2 and so on.
    var depth = 0
    /// The tasks it comes after that are not closed yet.
    var waitsOn: [UInt32] = []

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if depth > 0 {
                Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary).accessibilityLabel("Child agent")
                    .padding(.leading, CGFloat(min(depth, 4) - 1) * 16)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("#\(task.id) \(task.title)").lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var detail: String {
        let after = waitsOn.isEmpty ? "" : "after " + waitsOn.map { "#\($0)" }.joined(separator: ", ") + " · "
        // Not below its parent: the row says whose child it is.
        guard let parent = task.parent, depth == 0 else { return after + state }
        return "\(after)\(state) · child of \(parent.task.map { "#\($0) " } ?? "")\(parent.by)"
    }

    private var state: String {
        switch task.status.state {
        case "review" where task.parentWaits: "answer for \(task.parent?.by ?? "?")"
        case "starting": "starting for \(task.status.by ?? "?")"
        case "doing": "\(task.status.by ?? "?") since \(boardAgo(task.status.since ?? task.updated))"
        case "waiting": task.status.waits ?? ""
        case "blocked": "blocked: \(task.status.why ?? "")"
        default: "\(task.status.state) · for \(task.forWho) · \(boardAgo(task.updated))"
        }
    }
}

private struct MessageRow: View {
    let message: BoardMessage
    /// Its task's page.
    let openTask: (UInt32) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // #N is a button of its own: the text still selects, a ``` block
            // still copies.
            HStack(spacing: 4) {
                Text(message.saidBy).textSelection(.enabled)
                if let task = message.task {
                    Text("·")
                    Button("#\(task)") { openTask(task) }.buttonStyle(.borderless).foregroundStyle(.tint)
                }
                Text("· \(boardAgo(message.at))")
            }
            .font(.caption).foregroundStyle(.secondary)
            BoardText(text: message.text)
        }
    }
}

// MARK: - Sheets

private struct NewTaskSheet: View {
    let agents: [BoardAgent]
    /// The projects the Board knows, for the picker.
    let projects: [String]
    /// The Board's etd has Autopilot: offer its switch and Priority.
    let autopilot: Bool
    let add: (NewBoardTask) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var details = ""
    @State private var forWho: BoardWho = "anyone"
    /// "": none (etd: the caller's project).
    @State private var project = ""
    /// "xcode, gpu".
    @State private var needs = ""
    @State private var auto = false
    @State private var priority = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                TextField("Details", text: $details, axis: .vertical).lineLimit(3...10)
                Picker("For", selection: $forWho) {
                    Text("Anyone").tag("anyone")
                    Text("You").tag("you")
                    ForEach(agents) { Text($0.name).tag($0.name) }
                }
                Picker("Project", selection: $project) {
                    Text("None").tag("")
                    ForEach(projects, id: \.self) { Text($0).tag($0) }
                }
                TextField("Needs (xcode, gpu)", text: $needs)
                    .autocorrectionDisabled()
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                #endif
                if autopilot {
                    Section {
                        Toggle("Autopilot may run it", isOn: $auto)
                        Toggle("Priority", isOn: $priority)
                    } footer: {
                        if auto, !BoardRules.autopilotMayStart(forWho: forWho) {
                            Text("Autopilot starts only tasks for anyone.")
                        }
                    }
                }
            }
            .navigationTitle("New task")
            .boardInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        saving = true
                        let task = NewBoardTask(
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines), body: details, forWho: forWho,
                            project: project.isEmpty ? nil : project,
                            needs: needs.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty },
                            auto: auto, priority: priority)
                        Task {
                            if await add(task) { dismiss() }
                            saving = false
                        }
                    }

                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                }
            }
        }
    }
}

struct BoardComposeSheet: View {
    let title: String
    let send: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var sending = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Message", text: $text, axis: .vertical).lineLimit(3...10)
            }
            .navigationTitle(title)
            .boardInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        sending = true
                        Task {
                            if await send(text.trimmingCharacters(in: .whitespacesAndNewlines)) { dismiss() }
                            sending = false
                        }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - iPhone and Mac

extension View {
    /// The iPhone's small title; the Mac has no such thing.
    func boardInlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

extension ToolbarItemPlacement {
    /// A task's actions: the iPhone's bottom bar, the Mac's toolbar.
    static var boardActions: ToolbarItemPlacement {
        #if os(iOS)
        .bottomBar
        #else
        .primaryAction
        #endif
    }
}
