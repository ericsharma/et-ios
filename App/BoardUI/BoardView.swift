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

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                List {
                    if let error = board.error {
                        Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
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
                                ConfirmRow(confirm: confirm) { yes in await board.confirm(confirm, yes: yes) }
                                    .id(Self.confirmRow(confirm.id))
                                    .listRowBackground(markedConfirm == confirm.id ? Color.orange.opacity(0.15) : nil)
                                    .copyMenu(confirm.what)
                                    .swipeActions(edge: .leading) {
                                        Button("Confirm", systemImage: "checkmark") { Task { await board.confirm(confirm, yes: true) } }.tint(.green)
                                    }
                                    .swipeActions(edge: .trailing) {
                                        Button("Deny", systemImage: "xmark") { Task { await board.confirm(confirm, yes: false) } }.tint(.red)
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
                                        Button("Accept", systemImage: "checkmark") { Task { await board.change(task.id, .accept(tip: task.status.tip)) } }.tint(.green)
                                    }
                            }
                        }
                    }
                    Section("For you") {
                        if board.forYou.isEmpty {
                            Text(board.loaded ? "Nothing waits on you" : "Loading…").foregroundStyle(.secondary)
                        }
                        ForEach(board.forYou) { task in taskLink(task) }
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
                }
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
                case .usage: if let agents { UsagePage(agents: agents) }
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
                NewTaskSheet(agents: board.agents) { title, body, forWho in
                    await board.add(title: title, body: body, forWho: forWho)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let notice = board.notice {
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
            NavigationLink(value: task.id) { TaskRow(task: task, depth: depth) }
                .copyMenu("#\(task.id) \(task.title)")
                .swipeActions {
                    if !task.status.closed {
                        Button("Done", systemImage: "checkmark") { Task { await board.change(task.id, .done(note: "")) } }.tint(.green)
                    }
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
            .disabled(picked.isEmpty || starting)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }

    private func startPicked(on machine: String) {
        let ids = picked
        starting = true
        Task {
            let started = await board.start(ids, on: machine)
            starting = false
            // Not started: the error is at the top, and the picks stay.
            guard let started else { return }
            stopSelecting()
            // An older etd started only the first: stay, so its error shows.
            guard board.error == nil else { return }
            board.notice = "Started \(idsText(ids)) on \(started.machine)"
            // etd makes the manymux session after it answers.
            try? await Task.sleep(for: .seconds(2))
            openSession(started.machine, started.session, true)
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
    private(set) var loaded = false
    var error: String?
    /// A short line over the screen ("Woke trigkey/claude").
    var notice: String?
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

    #if DEBUG
    /// Answers from a file instead of the Board (`DebugReview`).
    var canned: [BoardReply]?
    #endif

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

    func refresh() async {
        do {
            let overview = try await ask(.overview)
            let list = try await ask(.list(all: false))
            let inbox = try await ask(.inbox(peek: true))
            forYou = overview.forYou ?? []
            agents = overview.agents ?? []
            open = list.tasks ?? []
            self.inbox = inbox.messages ?? []
            review = overview.review ?? []
            confirms = overview.confirms ?? []
            // An etd without Autopilot refuses the op: no card.
            autopilot = try? await ask(.autopilot)
            repos = (try? await ask(.repos))?.repos ?? []
            error = nil
            onOverview(overview)
        } catch {
            show(error, "refresh")
        }
        loaded = true
    }

    /// Runs one change; false (and `error` set) if it failed.
    @discardableResult
    func run(_ op: BoardOp, _ what: String) async -> BoardReply? {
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

    /// One change to task `id`; false (and `error` set) if it failed.
    @discardableResult
    func change(_ id: UInt32, _ change: BoardChange) async -> Bool {
        await run(.change(id, change), "change #\(id)") != nil
    }

    /// The owner's tap is the go-ahead to wake an idle agent (D3), so every
    /// message from the app asks etd to wake it.
    @discardableResult
    func tell(to: BoardWho, task: UInt32?, text: String) async -> Bool {
        guard let reply = await run(.tell(to: to, task: task, text: text, wake: true), "message to \(to)") else { return false }
        notice = reply.wake.flatMap { $0.isEmpty ? nil : $0 } ?? "Sent to \(to)"
        return true
    }

    /// One new agent on `machine` for the tasks `ids`, in that order (more
    /// than one: Board #220); returns its manymux session.
    func start(_ ids: [UInt32], on machine: String) async -> (machine: String, session: String)? {
        guard let id = ids.first else { return nil }
        let with = Array(ids.dropFirst())
        guard let reply = await run(.start(id, on: machine, with: with), "start \(idsText(ids))") else { return nil }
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
        guard let reply = await run(.reposFix(repo: checkout.name, machine: checkout.machine), "fix \(checkout.id)") else { return nil }
        if let task = reply.task, let waits = task.status.waits {
            notice = "\(checkout.machine) is off: #\(task.id) \(waits)"
            return nil
        }
        guard let machine = reply.machine, let session = reply.session else { return nil }
        log("Board: an agent brings \(checkout.id) level (\(session))")
        return (machine, session)
    }

    @discardableResult
    func add(title: String, body: String, forWho: BoardWho) async -> Bool {
        await run(.add(title: title, body: body, forWho: forWho), "new task") != nil
    }

    /// Confirm or Deny a change a shell asked for. An unknown, answered or
    /// expired id is an error; the list is stale then too, so it refreshes
    /// either way.
    func confirm(_ confirm: BoardConfirm, yes: Bool) async {
        let id = confirm.id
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
        await run(.autopilotSet(on: on), on ? "Autopilot on" : "Autopilot off")
    }

    @discardableResult
    func allow(project: String, forWho: BoardWho?, perDay: Int, until: Date?) async -> Bool {
        let until = until.map { UInt64($0.timeIntervalSince1970) }
        return await run(.allow(project: project, forWho: forWho, perDay: perDay, until: until), "approval for \(project)") != nil
    }

    func revoke(_ id: UInt32) async {
        await run(.revoke(id), "revoke approval #\(id)")
    }

    func markRead() async {
        await run(.inbox(peek: false), "mark read")
    }

    private func show(_ error: Error, _ what: String) {
        let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        log("Board: \(what) failed: \(text)")
        self.error = text
    }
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

    var body: some View {
        List {
            if let error = board.error {
                Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
            }
            if let task {
                Section {
                    Text(task.title).font(.headline).textSelection(.enabled)
                    Text(statusLine(task)).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                    if let by = task.status.by, let agent = AppRoute.agent(by) {
                        agentMenu(by, machine: agent.machine, session: agent.session, live: !task.status.closed)
                    }
                    if let body = task.body, !body.isEmpty {
                        BoardText(text: body)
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
                        .disabled(ReplyDraft.outgoing(reply).isEmpty || sending)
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
                    if task.status.closed {
                        Button("Reopen", systemImage: "arrow.uturn.backward") { act(.reopen) }
                    } else if task.status.state == "review" {
                        Button("Accept", systemImage: "checkmark.seal") { act(.accept(tip: task.status.tip)) }
                        Spacer()
                        Button("Revise", systemImage: "arrow.uturn.left.circle") { sendReply { await board.change(id, .revise($0, tip: nil)) } }
                            .disabled(ReplyDraft.outgoing(reply).isEmpty || sending)
                    } else {
                        if !task.status.held {
                            Menu("Start", systemImage: "play.circle") {
                                Section("Start an agent on") {
                                    ForEach(machines, id: \.self) { machine in
                                        Button(machine) { start(on: machine) }
                                    }
                                }
                            }
                            Spacer()
                        }
                        Button("Done", systemImage: "checkmark.circle") { sendReply { await board.change(id, .done(note: $0)) } }
                            .disabled(sending)
                        Spacer()
                        Menu("Give to", systemImage: "arrowshape.turn.up.right") {
                            Button("Anyone") { act(.give(to: "anyone")) }
                            Button("You") { act(.give(to: "you")) }
                            ForEach(board.agents) { agent in
                                Button(agent.name) { act(.give(to: agent.name)) }
                            }
                        }
                        Spacer()
                        Button("Drop", systemImage: "trash", role: .destructive) { sendReply { await board.change(id, .drop(note: $0)) } }
                            .disabled(sending)
                    }
                }
            }
        }
        .task {
            if reply.isEmpty, let kept = KeptReply.text(task: id) { reply = kept }
            await load()
        }
        .refreshable { await load() }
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
            guard let started = await board.start([id], on: machine) else {
                await load()
                return
            }
            // etd makes the manymux session after it answers.
            try? await Task.sleep(for: .seconds(2))
            openSession(started.machine, started.session, true)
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

/// "trigkey 1/1 · 5h 34% · wk 12%", or why it waits.
private func machineLine(_ m: AutopilotMachine) -> String {
    var parts = ["\(m.machine) \(m.running.count)/\(m.slots)"]
    if let five = m.fiveHour { parts.append("5h \(Int(five.used))%") }
    if let week = m.weekly { parts.append("wk \(Int(week.used))%") }
    if let why = m.why, !why.isEmpty { parts.append(why) }
    return parts.joined(separator: " · ")
}

private struct AutopilotPage: View {
    let board: BoardModel
    /// A running task's page.
    let openTask: (UInt32) -> Void
    @State private var adding = false

    var body: some View {
        List {
            if let error = board.error {
                Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
            }
            let autopilot = board.autopilot
            Section {
                Toggle("Autopilot", isOn: Binding(get: { autopilot?.on == true }, set: { on in Task { await board.setAutopilot(on) } }))
            } footer: {
                Text("Starts agents on approved tasks while a machine has unused Claude capacity: at most 80 % of the 5-hour window and 70 % of the weekly one. Deliveries wait for your Accept.")
            }
            Section("Machines") {
                ForEach(autopilot?.machines ?? []) { machine in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(machineLine(machine)).font(.body.monospaced()).textSelection(.enabled)
                        if let abilities = machine.abilitiesText, !abilities.isEmpty {
                            Text(abilities).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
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
                        if let until = machine.pausedUntil {
                            Text("Paused until \(Date(timeIntervalSince1970: TimeInterval(until)).formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
            }
            Section {
                ForEach(autopilot?.approvals ?? []) { approval in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(approval.project.isEmpty ? "Every project" : approval.project).font(.headline).textSelection(.enabled)
                        Text(approvalLine(approval)).font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Revoke", systemImage: "xmark.circle", role: .destructive) { Task { await board.revoke(approval.id) } }
                    }
                }
                Button("Allow a project…", systemImage: "plus") { adding = true }
            } header: {
                Text("Standing approvals")
            } footer: {
                Text("Tasks in an approved project run without asking, up to the count per day. Other tasks run only with their Autopilot switch on.")
            }
        }
        .navigationTitle("Autopilot")
        .boardInlineTitle()
        .sheet(isPresented: $adding) {
            AllowSheet(projects: board.knownProjects) { project, perDay, until in
                await board.allow(project: project, forWho: nil, perDay: perDay, until: until)
            }
        }
    }

    private func approvalLine(_ a: AutopilotApproval) -> String {
        var parts = ["\(a.usedToday ?? 0) of \(a.perDay) today"]
        if let who = a.forWho { parts.append("for \(who)") }
        if let until = a.until {
            parts.append("until \(Date(timeIntervalSince1970: TimeInterval(until)).formatted(date: .abbreviated, time: .omitted))")
        }
        return parts.joined(separator: " · ")
    }
}

private struct AllowSheet: View {
    let projects: [String]
    let allow: (String, Int, Date?) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var project = ""
    @State private var perDay = 6
    @State private var hasEnd = true
    @State private var until = Date.now.addingTimeInterval(7 * 86400)
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Project", selection: $project) {
                    ForEach(projects, id: \.self) { Text($0).tag($0) }
                }
                Stepper("\(perDay) tasks a day", value: $perDay, in: 1...50)
                Toggle("Ends", isOn: $hasEnd)
                if hasEnd {
                    DatePicker("Until", selection: $until, in: Date.now..., displayedComponents: .date)
                }
            }
            .navigationTitle("Allow a project")
            .boardInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Allow") {
                        saving = true
                        Task {
                            if await allow(project, perDay, hasEnd ? until : nil) { dismiss() }
                            saving = false
                        }
                    }
                    .disabled(project.isEmpty || saving)
                }
            }
            .onAppear { if project.isEmpty { project = projects.first ?? "" } }
        }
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
            .disabled(sending)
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
        // Not below its parent: the row says whose child it is.
        guard let parent = task.parent, depth == 0 else { return state }
        return "\(state) · child of \(parent.task.map { "#\($0) " } ?? "")\(parent.by)"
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
    let add: (String, String, BoardWho) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var details = ""
    @State private var forWho: BoardWho = "anyone"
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
            }
            .navigationTitle("New task")
            .boardInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        saving = true
                        Task {
                            if await add(title.trimmingCharacters(in: .whitespacesAndNewlines), details, forWho) { dismiss() }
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
