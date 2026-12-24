import ETCore
import SwiftUI
#if os(iOS)
import WidgetKit
#endif

/// The Board (PLAN-board T3, T4): what is for you, what each agent does,
/// the repositories that are not level on every machine, the logins' usage,
/// the open tasks by project, and messages to you. A
/// task page has the thread, Reply, Start, Done, Give to and Drop. A
/// message from here wakes an idle agent. The iPhone shows it full screen
/// (⋯ → Board), the Mac in its own window (⌘⇧B). It took in the Agents
/// screen (PLAN-ui-cleanup U8): Usage has the rest. Every row copies
/// (long-press), every text selects, and a ``` block has a Copy button.
struct BoardView: View {
    let board: BoardModel
    /// Every machine's agent processes and logins; nil off an iroh server.
    var agents: Agents?
    let machines: () -> [String]
    /// Opens a manymux session; `fresh`: just started, so list it first.
    let openSession: (_ machine: String, _ name: String, _ fresh: Bool) -> Void
    /// iPhone: closes the screen. Nil on the Mac.
    var done: (() -> Void)?
    @State private var adding = false
    @State private var messaging: BoardAgent?

    var body: some View {
        NavigationStack {
            List {
                if let error = board.error {
                    Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                }
                if let autopilot = board.autopilot {
                    Section {
                        NavigationLink { AutopilotPage(board: board) } label: { AutopilotCard(autopilot: autopilot) }
                            .copyMenu((autopilot.machines ?? []).map(machineLine).joined(separator: "\n"))
                    }
                }
                if !board.confirms.isEmpty {
                    Section {
                        ForEach(board.confirms) { confirm in
                            ConfirmRow(confirm: confirm) { yes in await board.confirm(confirm.id, yes: yes) }
                                .copyMenu(confirm.what)
                                .swipeActions(edge: .leading) {
                                    Button("Confirm", systemImage: "checkmark") { Task { await board.confirm(confirm.id, yes: true) } }.tint(.green)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button("Deny", systemImage: "xmark") { Task { await board.confirm(confirm.id, yes: false) } }.tint(.red)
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
                                    Button("Accept", systemImage: "checkmark") { Task { await board.change(task.id, .accept) } }.tint(.green)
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
                        ForEach(board.inbox) { MessageRow(message: $0) }
                    } header: {
                        HStack {
                            Text("Messages")
                            Spacer()
                            Button("Mark read") { Task { await board.markRead() } }.font(.caption)
                        }
                    }
                }
                if !board.agents.isEmpty || !unlisted.isEmpty {
                    Section("Agents") {
                        ForEach(board.agents) { agent in
                            Button { open(agent) } label: {
                                BoardAgentRow(agent: agent, process: agents?.agent(machine: agent.machine, mmSession: agent.session))
                            }
                                .buttonStyle(.plain)
                                .swipeActions {
                                    Button("Message", systemImage: "text.bubble") { messaging = agent }.tint(.blue)
                                }
                                .contextMenu {
                                    Button("Open session", systemImage: "terminal") { open(agent) }
                                    Button("Message", systemImage: "text.bubble") { messaging = agent }
                                    Button("Copy name", systemImage: "doc.on.doc") { Clipboard.copy(agent.name) }
                                }
                        }
                        ForEach(unlisted) { agent in
                            Button { openSession(agent.machine, agent.mmSession, false) } label: { ProcessRow(agent: agent) }
                                .buttonStyle(.plain)
                                .copyMenu("\(agent.machine)/\(agent.mmSession)")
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
                        NavigationLink { UsagePage(agents: agents) } label: {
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
            .navigationTitle("Board")
            .boardInlineTitle()
            .navigationDestination(for: UInt32.self) { id in
                TaskPage(board: board, id: id, machines: machines()) { machine, name in
                    openSession(machine, name, true)
                }
            }
            .toolbar {
                if let done {
                    ToolbarItem(placement: .cancellationAction) { Button("Done", action: done) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New task", systemImage: "plus") { adding = true }
                }
            }
            .sheet(isPresented: $adding) {
                NewTaskSheet(agents: board.agents) { title, body, forWho in
                    await board.add(title: title, body: body, forWho: forWho)
                }
            }
            .sheet(item: $messaging) { agent in
                BoardComposeSheet(title: "To \(agent.name)") { text in
                    await board.tell(to: agent.name, task: nil, text: text)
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
    }

    /// Running agents the Board does not list (no Board hook, e.g. Codex).
    private var unlisted: [Agents.Agent] {
        guard let agents else { return [] }
        let listed = Set(board.agents.map(\.name))
        return agents.running.filter { !listed.contains("\($0.machine)/\($0.mmSession)") }
    }

    private func taskLink(_ task: BoardTask, depth: Int = 0) -> some View {
        NavigationLink(value: task.id) { TaskRow(task: task, depth: depth) }
            .copyMenu("#\(task.id) \(task.title)")
            .swipeActions {
                if !task.status.closed {
                    Button("Done", systemImage: "checkmark") { Task { await board.change(task.id, .done(note: "")) } }.tint(.green)
                }
            }
    }

    private func open(_ agent: BoardAgent) {
        openSession(agent.machine, agent.session, false)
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

    init(host: @escaping () -> IrohHost?, log: @escaping (String) -> Void) {
        self.host = host
        self.log = log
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

    func ask(_ op: BoardOp) async throws -> BoardReply {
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
            #if os(iOS)
            Self.feedWidget(overview)
            #endif
        } catch {
            show(error, "refresh")
        }
        loaded = true
    }

    #if os(iOS)
    /// Reads the overview for the widget (on connect and foreground) and
    /// Home; nil if the Board did not answer.
    @discardableResult
    static func updateWidget(host: IrohHost?) async -> BoardReply? {
        guard let host, let overview = try? await host.board(.overview) else { return nil }
        feedWidget(overview)
        return overview
    }

    private static func feedWidget(_ overview: BoardReply) {
        // A change waiting for Confirm counts as for you, first (it expires
        // in 10 minutes); its id kept apart from the task ids.
        let confirms = (overview.confirms ?? []).map { BoardSnapshot.Item(id: .max - $0.id, title: "Confirm: \($0.what)", project: "") }
        let snapshot = BoardSnapshot(
            updated: .now,
            forYou: confirms + (overview.forYou ?? []).map { .init(id: $0.id, title: $0.title, project: $0.project ?? "") },
            unread: overview.unread ?? 0,
            working: (overview.agents ?? []).filter { $0.state == "working" }.count,
            review: overview.review?.count,
            running: overview.autopilot?.running)
        BoardRefresh.shared.forYou = snapshot.forYou.count
        if snapshot.save() { WidgetCenter.shared.reloadTimelines(ofKind: BoardSnapshot.widgetKind) }
    }
    #endif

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

    func change(_ id: UInt32, _ change: BoardChange) async {
        await run(.change(id, change), "change #\(id)")
    }

    /// The owner's tap is the go-ahead to wake an idle agent (D3), so every
    /// message from the app asks etd to wake it.
    @discardableResult
    func tell(to: BoardWho, task: UInt32?, text: String) async -> Bool {
        guard let reply = await run(.tell(to: to, task: task, text: text, wake: true), "message to \(to)") else { return false }
        notice = reply.wake.flatMap { $0.isEmpty ? nil : $0 } ?? "Sent to \(to)"
        return true
    }

    /// A new agent on `machine` for task `id`; returns its manymux session.
    func start(_ id: UInt32, on machine: String) async -> (machine: String, session: String)? {
        guard let reply = await run(.start(id, on: machine), "start #\(id)"),
              let machine = reply.machine, let session = reply.session else { return nil }
        log("Board: started #\(id) on \(machine) (\(session))")
        return (machine, session)
    }

    /// A new agent on the checkout's machine brings it level with origin;
    /// returns its manymux session.
    func fix(_ checkout: BoardCheckout) async -> (machine: String, session: String)? {
        guard let reply = await run(.reposFix(repo: checkout.name, machine: checkout.machine), "fix \(checkout.id)"),
              let machine = reply.machine, let session = reply.session else { return nil }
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
    func confirm(_ id: UInt32, yes: Bool) async {
        do {
            let reply = try await ask(.confirm(id, yes: yes))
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

private struct TaskPage: View {
    let board: BoardModel
    let id: UInt32
    let machines: [String]
    let openSession: (String, String) -> Void
    @State private var task: BoardTask?
    @State private var messages: [BoardMessage] = []
    @State private var children: [BoardChild] = []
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
                if task.status.state == "review" {
                    Section("Delivered") {
                        BoardText(text: task.status.delivery ?? "")
                        if task.parentWaits, let parent = task.parent {
                            Text("This answer is for \(parent.by), not for your review. You need to do nothing.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Accept marks it done\(task.branch.map { $0.isEmpty ? "" : " and merges \($0)" } ?? ""). Revise sends your reply below to the same agent.")
                            .font(.caption).foregroundStyle(.secondary)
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
                        .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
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
                        Button("Accept", systemImage: "checkmark.seal") { act(.accept) }
                        Spacer()
                        Button("Revise", systemImage: "arrow.uturn.left.circle") { act(.revise(takeReply())) }
                            .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                        Button("Done", systemImage: "checkmark.circle") { act(.done(note: takeReply())) }
                        Spacer()
                        Menu("Give to", systemImage: "arrowshape.turn.up.right") {
                            Button("Anyone") { act(.give(to: "anyone")) }
                            Button("You") { act(.give(to: "you")) }
                            ForEach(board.agents) { agent in
                                Button(agent.name) { act(.give(to: agent.name)) }
                            }
                        }
                        Spacer()
                        Button("Drop", systemImage: "trash", role: .destructive) { act(.drop(note: takeReply())) }
                    }
                }
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        if let reply = try? await board.ask(.show(id)) {
            task = reply.task
            messages = reply.messages ?? []
            children = reply.children ?? []
        } else if task == nil {
            board.error = "Couldn't load task #\(id)"
        }
    }

    private func takeReply() -> String {
        defer { reply = "" }
        return reply.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func act(_ change: BoardChange) {
        Task {
            await board.change(id, change)
            await load()
        }
    }

    private func start(on machine: String) {
        Task {
            guard let started = await board.start(id, on: machine) else { return }
            // etd makes the manymux session after it answers.
            try? await Task.sleep(for: .seconds(2))
            openSession(started.machine, started.session)
        }
    }

    private func send(_ task: BoardTask) {
        let text = takeReply()
        sending = true
        Task {
            if let agent = task.agent {
                await board.tell(to: agent, task: id, text: text)
            } else {
                await board.change(id, .note(text))
            }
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
        parts.append("from \(task.by), \(boardAgo(task.created))")
        return parts.joined(separator: " · ")
    }

    private struct Line: Hashable {
        var by: String
        var at: UInt64
        var text: String
    }

    /// Notes and messages, oldest first.
    private func thread(_ task: BoardTask) -> [Line] {
        let notes = (task.notes ?? []).map { Line(by: $0.by, at: $0.at, text: $0.text) }
        let said = messages.map { Line(by: "\($0.from) → \($0.to)", at: $0.at, text: $0.text) }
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
            if let next = autopilot.next {
                let why = autopilot.nextWhy.flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
                Text("Next: #\(next)\(why)").font(.caption)
            }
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
                            Text("Running " + machine.running.map { "#\($0)" }.joined(separator: ", ")).font(.caption)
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

/// A change a shell asked for: what, how long ago, Deny and Confirm.
private struct ConfirmRow: View {
    let confirm: BoardConfirm
    let answer: (Bool) async -> Void
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(confirm.what).lineLimit(3)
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
        case "blocked": "blocked: \(task.status.why ?? "")"
        default: "\(task.status.state) · for \(task.forWho) · \(boardAgo(task.updated))"
        }
    }
}

private struct BoardAgentRow: View {
    let agent: BoardAgent
    /// The same agent in its machine's process list: model and context.
    var process: Agents.Agent?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(agent.name).font(.body.monospaced())
                Spacer()
                Text(boardAgo(agent.seen)).font(.caption).foregroundStyle(.secondary)
            }
            let what = [agent.state, agent.project, process?.modelName, process?.contextText].compactMap { $0 }.filter { !$0.isEmpty }
            if !what.isEmpty {
                Text(what.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(agent.doing, id: \.id) { task in
                Text("#\(task.id) \(task.title)").font(.caption).lineLimit(1)
            }
        }
    }

    private var color: Color {
        switch agent.state {
        case "working": .green
        case "needs-you": .orange
        case "done": .blue
        default: .gray
        }
    }
}

/// A running agent the Board does not list, in the shape of its rows.
private struct ProcessRow: View {
    let agent: Agents.Agent

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Circle().fill(agent.status == "busy" ? .green : .gray).frame(width: 8, height: 8)
                Text("\(agent.machine)/\(agent.mmSession)").font(.body.monospaced())
                Spacer()
                if let profile = agent.profile { AgentMark(profile: profile, size: 14) }
            }
            let what = [agent.status, agent.modelName, agent.contextText, LogbookSession.tilde(agent.cwd)]
            Text(what.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

private struct MessageRow: View {
    let message: BoardMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(message.from)\(message.task.map { " · #\($0)" } ?? "") · \(boardAgo(message.at))")
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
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

private struct BoardComposeSheet: View {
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
