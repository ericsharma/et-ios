import struct EtLink.AgentProfile
import ETCore
import SwiftUI

/// The first screen (docs/PLAN-focus.md §3.1): who needs you, then who
/// works, then the rest; shells and old agents in one closed row. The button
/// in the header shows the same sessions by machine.
struct HomeView: View {
    let session: SessionController
    let openBoard: () -> Void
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
        .alert("Restore", isPresented: Binding(get: { session.mmRestoreOutput != nil }, set: { if !$0 { session.mmRestoreOutput = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.mmRestoreOutput ?? "")
        }
    }
}

/// A tap on a session's title: the ranked list over it, to go anywhere.
struct AgentSwitcher: View {
    @Environment(\.dismiss) private var dismiss
    let session: SessionController
    let openBoard: () -> Void

    var body: some View {
        NavigationStack {
            AgentList(session: session, openBoard: { dismiss(); openBoard() }) { row in
                session.openMm(machine: row.machine, name: row.name)
                dismiss()
            }
            .navigationTitle(session.feed.headline)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The ranked list: Home, and the sheet over a session.
struct AgentList: View {
    let session: SessionController
    let openBoard: () -> Void
    let open: (AgentFeed.Row) -> Void
    @State private var actions = SessionActions()
    @AppStorage("home.showQuiet") private var showQuiet = false
    @State private var replyTo: ReplyRequest?

    private var feed: AgentFeed { session.feed }

    var body: some View {
        List {
            if feed.waiting > 0 {
                Section {
                    ForEach(feed.confirms) { ConfirmCard(confirm: $0, session: session) }
                    ForEach(feed.rows(in: .asks)) { row in
                        AskCard(row: row, session: session, open: { open(row) }, reply: { replyTo = $0 })
                            .contextMenu { menu(row) }
                    }
                    ForEach(feed.review) { ReviewCard(task: $0, session: session, openBoard: openBoard) }
                }
            }
            group(.working, "Working")
            group(.done, "Finished")
            group(.read, "Seen")
            if feed.tasksForYou > 0 {
                Section {
                    Button(action: openBoard) {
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
            if let missing = session.mmMissing {
                ClosedSessions(session: session, checkpoint: missing.checkpoint, closed: missing.sessions)
            }
            quiet
        }
        .animation(.snappy, value: feed.rows.map(\.id))
        // Rows do not move under a finger.
        .onScrollPhaseChange { _, phase in
            feed.hold = phase != .idle
            if phase == .idle { session.rerank() }
        }
        .refreshable {
            await session.refreshMachines()
            await feed.refresh()
            session.rerank()
        }
        .sessionActions($actions, session: session)
        .sheet(item: $replyTo) { ReplySheet(session: session, request: $0) }
        .task {
            while !Task.isCancelled {
                if session.state == .connected {
                    await feed.refresh()
                    session.rerank()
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
        Button { open(row) } label: { HomeRow(row: row, here: isHere(row)) }
            .tint(.primary) // not blue text
            .contextMenu { menu(row) }
    }

    private func isHere(_ row: AgentFeed.Row) -> Bool {
        session.currentWindow?.mm.map { $0.machine == row.machine && $0.name == row.name } ?? false
    }

    private func menu(_ row: AgentFeed.Row) -> some View {
        actions.menu($actions, session: session, machine: row.machine, name: row.name)
    }
}

/// One session: its title, the agent's last words, the project and machine.
struct HomeRow: View {
    let row: AgentFeed.Row
    /// It is the session on the screen (in the switcher).
    var here = false
    /// By machine: the section says the machine already.
    var machine = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            GroupDot(group: row.group)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.displayTitle)
                        .font(row.group == .quiet ? .body : .body.weight(.semibold))
                        .foregroundStyle(row.group == .quiet ? .secondary : .primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(here ? "here" : row.age()).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                if let said, row.group != .quiet {
                    Text(said).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(row.group == .done ? 2 : 1)
                }
                HStack(spacing: 6) {
                    if let profile = row.profile { AgentMark(profile: profile, size: 13) }
                    if let place { Text(place).lineLimit(1) }
                    // Someone else has it open too.
                    if row.attached > 0, !here { Label("\(row.attached)", systemImage: "person.fill") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var place: String? {
        // A shell's name is all it has: its title often repeats it.
        machine ? row.place : row.project ?? row.name
    }

    private var said: String? { row.group == .asks ? row.wants : row.said }
}

/// Orange waits, green works, blue finished; a ring for what is read.
struct GroupDot: View {
    let group: AgentGroup

    var body: some View {
        Circle()
            .fill(group == .read || group == .quiet ? Color.clear : color)
            .strokeBorder(color, lineWidth: 1.5)
            .frame(width: 9, height: 9)
            .accessibilityLabel(label)
    }

    private var color: Color {
        switch group {
        case .asks: .orange
        case .working: .green
        case .done: Theme.accent
        case .read, .quiet: .secondary.opacity(0.6)
        }
    }

    private var label: String {
        switch group {
        case .asks: "waits for you"
        case .working: "working"
        case .done: "finished"
        case .read: "seen"
        case .quiet: "quiet"
        }
    }
}

// MARK: - Cards: what waits for an answer

extension AgentFeed.Row {
    /// What it waits for: its question, else a permission prompt.
    var wants: String { ask?.text ?? "Needs your permission" }
}

/// An agent that waits: its question with Yes, Reply and the mic. At a
/// permission prompt only Open: a typed line could pick the wrong item.
private struct AskCard: View {
    let row: AgentFeed.Row
    let session: SessionController
    let open: () -> Void
    let reply: (ReplyRequest) -> Void
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 6) {
                    CardHead(title: row.displayTitle, age: row.age())
                    Text(row.wants).font(.headline).lineLimit(7).multilineTextAlignment(.leading)
                    HStack {
                        Text(row.place).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("Open").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let ask = row.ask {
                HStack(spacing: 10) {
                    if ask.yes {
                        Button { send(ask) } label: { Text("Yes").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 30) }
                            .buttonStyle(.borderedProminent)
                    }
                    Button { reply(ReplyRequest(row: row, ask: ask, dictate: false)) } label: {
                        Text("Reply").frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.bordered)
                    Button { reply(ReplyRequest(row: row, ask: ask, dictate: true)) } label: {
                        Image(systemName: "mic.fill").frame(minWidth: 30, minHeight: 30)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Dictate a reply")
                }
                .disabled(sending)
            }
        }
        .swipeActions(edge: .trailing) {
            if row.ask != nil {
                Button("Not now", systemImage: "moon.zzz") { session.feed.putAside(row); session.rerank() }.tint(.indigo)
            }
        }
    }

    private func send(_ ask: AgentFeed.Ask) {
        sending = true
        Task {
            _ = await session.answer(row, ask, with: "Yes")
            sending = false
        }
    }
}

/// Which question the reply sheet answers.
struct ReplyRequest: Identifiable {
    let row: AgentFeed.Row
    let ask: AgentFeed.Ask
    /// Start with the mic.
    let dictate: Bool

    var id: String { ask.id }
}

/// A typed or dictated answer to one question.
struct ReplySheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: SessionController
    let request: ReplyRequest
    @State private var text = ""
    @State private var sending = false
    @State private var voice = VoiceInput()
    @FocusState private var typing: Bool

    private var listening: Bool { voice.state == .listening }
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(request.ask.text).font(.headline).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .bottom, spacing: 10) {
                    TextField(listening ? "Listening…" : "Your answer", text: listening ? .constant(voice.text) : $text, axis: .vertical)
                        .lineLimit(2...8)
                        .focused($typing)
                        .disabled(listening)
                        .padding(10)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
                    Button { Task { await toggleMic() } } label: {
                        Image(systemName: listening ? "stop.fill" : "mic.fill")
                            .foregroundStyle(listening ? .white : Color(Theme.background))
                            .frame(width: 44, height: 44)
                            .background(listening ? Color.red : Theme.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(voice.state == .stopping)
                    .accessibilityLabel(listening ? "Stop" : "Dictate")
                }
                if let error = voice.error { Text(error).font(.caption).foregroundStyle(.red) }
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle(request.row.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { Task { await send() } }.disabled(sending || voice.state == .stopping || (empty && !listening))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { if request.dictate { await toggleMic() } else { typing = true } }
        .onDisappear { Task { _ = await voice.stop() } }
    }

    private func toggleMic() async {
        if listening {
            let heard = await voice.stop()
            let fixed = Vocabulary.shared.correct(heard, mention: request.row.profile?.mention)
            text = [text, fixed].filter { !$0.isEmpty }.joined(separator: " ")
        } else {
            Speaker.shared.stop()
            typing = false
            await voice.start(contextualStrings: Vocabulary.shared.contextualStrings, languageModel: Vocabulary.shared.languageModel)
        }
    }

    /// Send while listening ends the dictation first.
    private func send() async {
        if listening { await toggleMic() }
        guard !empty else { return }
        sending = true
        if await session.answer(request.row, request.ask, with: text) { dismiss() }
        sending = false
    }
}

/// Under a session's header while another agent waits (docs/PLAN-focus.md
/// §3.2): it stays until that is answered. One swipe left goes there too.
struct NextBar: View {
    let session: SessionController

    var body: some View {
        if session.state == .connected, let next = session.nextAsking {
            Button { session.currentWindowID = next.page.id } label: {
                HStack(spacing: 8) {
                    GroupDot(group: .asks)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Next: \(next.row.displayTitle)").font(.footnote.weight(.semibold))
                        Text(next.row.wants).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Color.orange.opacity(0.14))
            .accessibilityHint("Opens the agent that waits for you")
            // Answered at its machine or on another device: it goes away.
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(10))
                    guard !Task.isCancelled else { return }
                    await session.newsInSession()
                }
            }
        }
    }
}

private struct ConfirmCard: View {
    let confirm: BoardConfirm
    let session: SessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHead(title: "Confirm a change", age: boardAgo(confirm.asked))
            Text(confirm.what).font(.headline)
            CardButtons(session: session, main: "Confirm", other: "Deny",
                        mainOp: .confirm(confirm.id, yes: true), otherOp: .confirm(confirm.id, yes: false))
        }
    }
}

private struct ReviewCard: View {
    let task: BoardTask
    let session: SessionController
    let openBoard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHead(title: "Work to review" + (task.project.map { " · \($0)" } ?? ""), age: boardAgo(task.updated))
            Text(task.title).font(.headline)
            if let delivery = task.status.delivery, !delivery.isEmpty {
                Text(delivery).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
            }
            CardButtons(session: session, main: "Accept", other: "Read more", mainOp: .change(task.id, .accept), otherAction: openBoard)
        }
    }
}

private struct CardHead: View {
    let title: String
    let age: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.orange).lineLimit(1)
            Spacer()
            Text(age).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Two buttons with an own tap area each; the answer goes to the Board.
private struct CardButtons: View {
    let session: SessionController
    let main: String
    let other: String
    let mainOp: BoardOp
    var otherOp: BoardOp?
    var otherAction: () -> Void = {}
    @State private var sending = false

    var body: some View {
        HStack(spacing: 10) {
            Button { send(mainOp) } label: { Text(main).fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 30) }
                .buttonStyle(.borderedProminent)
            Button {
                if let otherOp { send(otherOp) } else { otherAction() }
            } label: { Text(other).frame(maxWidth: .infinity, minHeight: 30) }
                .buttonStyle(.bordered)
        }
        .disabled(sending)
    }

    private func send(_ op: BoardOp) {
        sending = true
        Task {
            if let error = await session.feed.answer(op) { session.flash(error) }
            sending = false
        }
    }
}
