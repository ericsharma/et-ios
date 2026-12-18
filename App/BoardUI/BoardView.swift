import SwiftUI
#if os(iOS)
import WidgetKit
#endif

/// The Board (PLAN-board T3, T4): what is for you, what each agent does,
/// the open tasks by project, and messages to you. A task page has the
/// thread, Reply, Start, Done, Give to and Drop. A message from here wakes
/// an idle agent. The iPhone shows it full screen (⋯ → Board), the Mac in
/// its own window (⌘⇧B).
struct BoardView: View {
    let board: BoardModel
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
                    Text(error).font(.footnote).foregroundStyle(.red)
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
                if !board.agents.isEmpty {
                    Section("Agents") {
                        ForEach(board.agents) { agent in
                            Button { open(agent) } label: { BoardAgentRow(agent: agent) }
                                .buttonStyle(.plain)
                                .swipeActions {
                                    Button("Message", systemImage: "text.bubble") { messaging = agent }.tint(.blue)
                                }
                                .contextMenu {
                                    Button("Open session", systemImage: "terminal") { open(agent) }
                                    Button("Message", systemImage: "text.bubble") { messaging = agent }
                                }
                        }
                    }
                }
                ForEach(board.projects, id: \.self) { project in
                    Section(project.isEmpty ? "Tasks" : project) {
                        ForEach(board.tasks(in: project)) { task in taskLink(task) }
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
    }

    private func taskLink(_ task: BoardTask) -> some View {
        NavigationLink(value: task.id) { TaskRow(task: task) }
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
        Set(others.map { $0.project ?? "" }).sorted()
    }

    func tasks(in project: String) -> [BoardTask] {
        others.filter { ($0.project ?? "") == project }
    }

    private var others: [BoardTask] {
        let mine = Set(forYou.map(\.id))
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
    /// Reads the overview for the widget alone (on connect and foreground).
    static func updateWidget(host: IrohHost?) async {
        guard let host, let overview = try? await host.board(.overview) else { return }
        feedWidget(overview)
    }

    private static func feedWidget(_ overview: BoardReply) {
        let snapshot = BoardSnapshot(
            updated: .now,
            forYou: (overview.forYou ?? []).map { .init(id: $0.id, title: $0.title, project: $0.project ?? "") },
            unread: overview.unread ?? 0,
            working: (overview.agents ?? []).filter { $0.state == "working" }.count)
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

    @discardableResult
    func add(title: String, body: String, forWho: BoardWho) async -> Bool {
        await run(.add(title: title, body: body, forWho: forWho), "new task") != nil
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
    @State private var reply = ""
    @State private var sending = false

    var body: some View {
        List {
            if let error = board.error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if let task {
                Section {
                    Text(task.title).font(.headline)
                    Text(statusLine(task)).font(.subheadline).foregroundStyle(.secondary)
                    if let body = task.body, !body.isEmpty {
                        Text(body).textSelection(.enabled)
                    }
                    ForEach(task.refs ?? [], id: \.self) { ref in
                        Text(ref).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                Section("Thread") {
                    let lines = thread(task)
                    if lines.isEmpty { Text("No notes or messages yet").foregroundStyle(.secondary) }
                    ForEach(lines, id: \.self) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(line.by) · \(boardAgo(line.at))").font(.caption).foregroundStyle(.secondary)
                            Text(line.text).textSelection(.enabled)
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
                ToolbarItemGroup(placement: .boardActions) {
                    if task.status.closed {
                        Button("Reopen", systemImage: "arrow.uturn.backward") { act(.reopen) }
                    } else {
                        if task.status.state != "doing" {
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

    private func statusLine(_ task: BoardTask) -> String {
        var parts = [task.status.state]
        if let by = task.status.by { parts.append("by \(by)") }
        if let why = task.status.why { parts.append(why) }
        parts.append("for \(task.forWho)")
        if let project = task.project, !project.isEmpty { parts.append(project) }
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

// MARK: - Rows

private struct TaskRow: View {
    let task: BoardTask

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("#\(task.id) \(task.title)").lineLimit(2)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var detail: String {
        switch task.status.state {
        case "doing": "\(task.status.by ?? "?") since \(boardAgo(task.status.since ?? task.updated))"
        case "blocked": "blocked: \(task.status.why ?? "")"
        default: "\(task.status.state) · for \(task.forWho) · \(boardAgo(task.updated))"
        }
    }
}

private struct BoardAgentRow: View {
    let agent: BoardAgent

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(agent.name).font(.body.monospaced())
                Spacer()
                Text(boardAgo(agent.seen)).font(.caption).foregroundStyle(.secondary)
            }
            let what = [agent.state, agent.project].compactMap { $0 }.filter { !$0.isEmpty }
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

private struct MessageRow: View {
    let message: BoardMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(message.from)\(message.task.map { " · #\($0)" } ?? "") · \(boardAgo(message.at))")
                .font(.caption).foregroundStyle(.secondary)
            Text(message.text).textSelection(.enabled)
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
