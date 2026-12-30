import struct EtLink.AgentProfile
import ETCore
import SwiftUI

// The rows and cards of the ranked list (docs/PLAN-focus.md §3.1): the
// iPhone's Home, the iPad's and the Mac's sidebar.

/// One session: its title, the agent's last words, the project and machine.
struct HomeRow: View {
    let row: AgentFeed.Row
    /// It is the session on the screen.
    var here = false
    /// By machine: the section says the machine already.
    var machine = true
    /// Who else has it open; nil: not known for the one on the screen.
    var others: Int?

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
                    if row.managed { ManagedBadge(ended: row.ended != nil) }
                    if let place { Text(place).lineLimit(1) }
                    let others = others ?? (here ? 0 : row.attached)
                    if others > 0 { Label("\(others)", systemImage: "person.fill") }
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

/// A managed session (plans/012): etd runs it, with no terminal.
struct ManagedBadge: View {
    var ended = false

    var body: some View {
        Text(ended ? "Managed · ended" : "Managed")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Color.secondary.opacity(0.18), in: Capsule())
            .accessibilityLabel(ended ? "Managed session, ended: no terminal" : "Managed session: no terminal")
            .help("etd runs this Pi without a terminal. Its page is all there is.")
    }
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
    /// What it waits for: its question, else a permission prompt or an error.
    var wants: String {
        guard ask == nil, !asksLive else { return wantsInWidget }
        if let failure, !failure.isEmpty { return "Stopped by an error: \(failure)" }
        if failure == nil, let wantsAtPrompt, !wantsAtPrompt.isEmpty { return wantsAtPrompt }
        return wantsInWidget
    }

    /// The same for the Home Screen: a live question's words, a command and an
    /// error stay in the app.
    var wantsInWidget: String {
        ask?.text ?? (asksLive ? "Waits for your choice" : failure != nil ? "Stopped by an error" : "Needs your permission")
    }
}

/// Which question a reply sheet answers.
struct ReplyRequest: Identifiable {
    let row: AgentFeed.Row
    let ask: AgentFeed.Ask
    /// Start with the mic.
    let dictate: Bool

    var id: String { ask.id }
}

/// An agent that waits: its question with Yes, Reply and the mic. At a
/// permission prompt only Open: a typed line could pick the wrong item.
struct AskCard: View {
    let row: AgentFeed.Row
    let open: () -> Void
    let yes: @MainActor (AgentFeed.Ask) async -> Void
    let reply: (ReplyRequest) -> Void
    let notNow: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 6) {
                    CardHead(title: row.displayTitle, age: row.age())
                    Text(row.wants).font(.headline).foregroundStyle(.primary).lineLimit(7).multilineTextAlignment(.leading)
                    HStack {
                        Text(row.place).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        // The Mac can be light, and this blue is not for that.
                        Text("Open").font(.subheadline.weight(.semibold))
                            .foregroundStyle(scheme == .dark ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tint))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let ask = row.ask {
                HStack(spacing: 10) {
                    if ask.yes {
                        Button { send(ask) } label: { CardButton(title: "Yes", main: true) }
                            .buttonStyle(.borderedProminent)
                    }
                    Button { reply(ReplyRequest(row: row, ask: ask, dictate: false)) } label: { CardButton(title: "Reply") }
                        .buttonStyle(.bordered)
                    Button { reply(ReplyRequest(row: row, ask: ask, dictate: true)) } label: {
                        Image(systemName: "mic.fill").frame(minWidth: CardButton.height, minHeight: CardButton.height)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Dictate a reply")
                }
                .disabled(sending)
            }
        }
        .swipeActions(edge: .trailing) {
            if row.ask != nil {
                Button("Not now", systemImage: "moon.zzz", action: notNow).tint(.indigo)
            }
        }
    }

    private func send(_ ask: AgentFeed.Ask) {
        sending = true
        Task {
            await yes(ask)
            sending = false
        }
    }
}

/// A typed or dictated answer to one question.
struct ReplySheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: ReplyRequest
    @State private var words: Dictation
    /// True: the question is over, and the sheet closes.
    let answer: @MainActor (String) async -> Bool
    @State private var sending = false
    @FocusState private var typing: Bool

    init(request: ReplyRequest, words: Dictation, answer: @escaping @MainActor (String) async -> Bool) {
        self.request = request
        _words = State(initialValue: words)
        self.answer = answer
    }

    var body: some View {
        sheet
            .dictation(words)
            .task {
                words.mention = request.row.profile?.mention
                if request.dictate { await words.toggle() } else { typing = true }
            }
    }

    #if os(iOS)
    private var sheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                question
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle(request.row.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buttons }
        }
        .presentationDetents([.medium, .large])
    }
    #else
    private var sheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.row.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
            question
        }
        .padding(20)
        .frame(width: 460)
        .toolbar { buttons }
    }
    #endif

    @ViewBuilder private var question: some View {
        Text(request.ask.text).font(.headline).fixedSize(horizontal: false, vertical: true)
        DictationField(dictation: words, placeholder: "Your answer", typing: $typing) { Task { await send() } }
    }

    @ToolbarContentBuilder private var buttons: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
            Button("Send") { Task { await send() } }
                .disabled(sending || words.stopping || (words.empty && !words.listening))
        }
    }

    /// Send while listening ends the dictation first.
    private func send() async {
        await words.finish()
        guard !words.empty, !sending else { return }
        sending = true
        if await answer(words.text) { dismiss() }
        sending = false
    }
}

struct ConfirmCard: View {
    let confirm: BoardConfirm
    let answer: @MainActor (BoardOp) async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHead(title: "Confirm a change", age: boardAgo(confirm.asked))
            Text(confirm.what).font(.headline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            if let text = confirm.text, !text.isEmpty { ConfirmText(text: text) }
            CardButtons(main: "Confirm", other: "Deny", onMain: { await answer(confirm.answer(yes: true)) },
                        onOther: { await answer(confirm.answer(yes: false)) })
        }
    }
}

struct ReviewCard: View {
    let task: BoardTask
    let answer: @MainActor (BoardOp) async -> Void
    /// Changes: the delivery's branch (docs/PLAN-review.md §4); Read more,
    /// for a task with no branch: its page.
    let open: (AppRoute) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHead(title: "Work to review" + (task.project.map { " · \($0)" } ?? ""), age: boardAgo(task.updated))
            Text(task.title).font(.headline).foregroundStyle(.primary)
            if let delivery = task.status.delivery, !delivery.isEmpty {
                Text(delivery).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
            }
            let branch = !(task.branch ?? "").isEmpty
            CardButtons(main: "Accept", other: branch ? "Changes" : "Read more",
                        onMain: { await answer(.change(task.id, .accept(tip: task.status.tip))) },
                        onOther: { open(branch ? .boardChanges(task.id) : .boardTask(task.id)) })
        }
    }
}

/// An agent's question on the Board with its choices (Board #447): a tap
/// answers it and closes the task, and etd sends the answer to the agent;
/// Reply opens the task's page, for other words.
struct QuestionCard: View {
    let task: BoardTask
    let answer: @MainActor (BoardOp) async -> Void
    let open: (AppRoute) -> Void
    @State private var sending = false

    var body: some View {
        let choices = BoardQuestion.ordered(task.choices ?? [])
        let text = task.askText
        VStack(alignment: .leading, spacing: 10) {
            CardHead(title: "Question from \(task.agent ?? task.by)", age: boardAgo(task.created))
            Text(task.title).font(.headline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            if !text.isEmpty {
                Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
            }
            if let questions = task.questions, !questions.isEmpty {
                // Several at once (Board #455): a row for each, then Send.
                QuestionsForm(questions: questions) { send($0) } trailing: { reply }
                    .disabled(sending)
            } else {
                ChoiceButtons(choices: choices, label: BoardQuestion.label, main: { BoardQuestion.recommended(choices[$0]) }) { i in
                    send(choices[i])
                } trailing: {
                    reply
                }
                .disabled(sending)
            }
        }
    }

    private var reply: some View {
        Button("Reply") { open(.boardTask(task.id)) }
            .buttonStyle(.borderless).font(.footnote)
            .accessibilityHint("Opens the task, to answer in other words")
    }

    private func send(_ choice: String) {
        sending = true
        Task {
            await answer(.change(task.id, .done(note: choice)))
            sending = false
        }
    }
}

/// Answers to tap: in a row while they are few and short, else one under the
/// other. A live agent's question and a Board question.
struct ChoiceButtons<Trailing: View>: View {
    let choices: [String]
    var label: (String) -> String = { $0 }
    /// Bold: the agent's first, or the one it recommends.
    var main: (Int) -> Bool = { $0 == 0 }
    /// Filled: the one picked, of one of several questions (Board #455).
    var selected: (Int) -> Bool = { _ in false }
    let answer: (Int) -> Void
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        let wide = choices.count > 2 || choices.contains { label($0).count > 14 }
        let layout = wide ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            ForEach(Array(choices.enumerated()), id: \.offset) { i, choice in
                button(i, choice, wide: wide)
            }
            trailing()
        }
    }

    @ViewBuilder private func button(_ i: Int, _ choice: String, wide: Bool) -> some View {
        let tap = Button {
            answer(i)
        } label: {
            Text(label(choice)).fontWeight(main(i) ? .semibold : .regular)
                .frame(maxWidth: wide ? .infinity : CardButton.widest, minHeight: CardButton.height)
        }
        .tint(.orange)
        .accessibilityLabel("Answer: \(label(choice))")
        if selected(i) {
            tap.buttonStyle(.borderedProminent).accessibilityAddTraits(.isSelected)
        } else {
            tap.buttonStyle(.bordered)
        }
    }
}

/// Several questions on one card (Board #455): a row of choices for each,
/// a tap picks one, and Send answers all of them in one note once each has
/// one. Nothing is ever picked for the owner.
struct QuestionsForm<Trailing: View>: View {
    let questions: [BoardAsk]
    let send: (String) -> Void
    @ViewBuilder let trailing: () -> Trailing
    @State private var picked: [Int: String] = [:]

    var body: some View {
        let answer = BoardQuestion.answer(questions.map(\.text), picked: questions.indices.map { picked[$0] })
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(questions.enumerated()), id: \.offset) { n, question in
                let choices = BoardQuestion.ordered(question.choices)
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(n + 1). \(question.text)").font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    ChoiceButtons(choices: choices, label: BoardQuestion.label, main: { BoardQuestion.recommended(choices[$0]) },
                                  selected: { picked[n] == choices[$0] }) { i in
                        picked[n] = choices[i]
                    } trailing: {
                        EmptyView()
                    }
                }
            }
            HStack(spacing: 12) {
                Button {
                    if let answer { send(answer) }
                } label: {
                    Text("Send").fontWeight(.semibold).frame(minWidth: 80, minHeight: CardButton.height)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(answer == nil)
                if answer == nil {
                    let left = questions.count - picked.count
                    Text(left == 1 ? "1 question left" : "\(left) questions left").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                trailing()
            }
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

/// The label of a card's button: as wide as it can be, and as high as a
/// finger needs, or a pointer.
struct CardButton: View {
    let title: String
    var main = false

    #if os(iOS)
    static let height: CGFloat = 30
    /// Alone on a page.
    static let widest = CGFloat.infinity
    #else
    static let height: CGFloat = 18
    static let widest: CGFloat = 220
    #endif

    var body: some View {
        Text(title).fontWeight(main ? .semibold : nil).frame(maxWidth: .infinity, minHeight: Self.height)
    }
}

/// Two buttons with an own tap area each.
private struct CardButtons: View {
    let main: String
    let other: String
    let onMain: @MainActor () async -> Void
    let onOther: @MainActor () async -> Void
    @State private var sending = false

    var body: some View {
        HStack(spacing: 10) {
            Button { run(onMain) } label: { CardButton(title: main, main: true) }
                .buttonStyle(.borderedProminent)
            Button { run(onOther) } label: { CardButton(title: other) }
                .buttonStyle(.bordered)
        }
        .disabled(sending)
    }

    private func run(_ action: @escaping @MainActor () async -> Void) {
        sending = true
        Task {
            await action()
            sending = false
        }
    }
}

// MARK: - The next one

/// Over a session while another agent waits (docs/PLAN-focus.md §3.2): it
/// stays until that is answered.
struct NextBar: View {
    let row: AgentFeed.Row
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                GroupDot(group: .asks)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Next: \(row.displayTitle)").font(.footnote.weight(.semibold))
                    Text(row.wants).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Not under a sidebar.
        .background(Color.orange.opacity(0.14), ignoresSafeAreaEdges: .vertical)
        .accessibilityHint("Opens the agent that waits for you")
    }
}

/// Sessions the hub's checkpoint has that are not running: one row, Restore
/// at hand, the list behind the disclosure. Swipe hides them. Home on the
/// iPhone, the sidebar on the Mac.
struct ClosedSessions<Desk: AgentDesk>: View {
    let desk: Desk
    let missing: ClosedSessionsState.Missing
    @State private var expanded = false

    var body: some View {
        #if os(iOS)
        Section {
            DisclosureGroup(isExpanded: $expanded) { list } label: {
                label.swipeActions { Button("Hide", systemImage: "eye.slash") { desk.hideMissing() } }
            }
        } footer: {
            if expanded { Text(Self.about(desk)) }
        }
        #else
        // The sidebar's own collapsible section: a DisclosureGroup in its
        // outline list makes AppKit crash on a later update (a header cast,
        // Board #430).
        Section(isExpanded: $expanded) {
            list
            Text(Self.about(desk)).font(.caption).foregroundStyle(.secondary)
        } header: {
            label
        }
        #endif
    }

    /// The saved sessions, and Hide.
    @ViewBuilder private var list: some View {
        ForEach(missing.sessions, id: \.target) { saved in
            VStack(alignment: .leading, spacing: 2) {
                Text(saved.target).font(.callout.monospaced())
                Text(saved.command).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        Button("Hide", systemImage: "eye.slash") { desk.hideMissing() }
    }

    private var label: some View {
        let closed = missing.sessions
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(closed.count) closed session\(closed.count == 1 ? "" : "s")")
                Text("Saved \(missing.checkpoint.savedAgo) ago · \(closed.map(\.target).joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if desk.mmRestoring {
                ProgressView().controlSize(.small)
            } else {
                Button("Restore") { desk.restoreCheckpoint() }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .contextMenu { Button("Hide", systemImage: "eye.slash") { desk.hideMissing() } }
    }

    private static func about(_ desk: Desk) -> String {
        "From the checkpoint \(desk.hubName ?? "the hub") saves every 15 minutes. Restore starts these again; running sessions are left alone."
    }
}
