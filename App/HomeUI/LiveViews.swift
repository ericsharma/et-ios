import ETCore
import SwiftUI

// What a live agent does, and what goes to it (plans/011): over a page's
// message field, and its questions on Home too. The iPhone, the iPad and the
// Mac share them.

/// A question of the agent's side: who asks, all it says, and its choices.
/// Not the Board's Confirm, and not a question at the end of a reply.
struct LiveAskCard: View {
    let ask: LiveAsk
    /// Home: the session it comes from.
    var from: String?
    /// Opens its session (Home).
    var open: (() -> Void)?
    let answer: @MainActor (Int) async -> Void
    /// A managed Pi's text answer, or no answer (nil): only where the
    /// agent offers them (plans/012).
    var answerText: (@MainActor @Sendable (String?) async -> Void)?
    @State private var typed: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(ask.question.asker, systemImage: "questionmark.bubble.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                Spacer(minLength: 8)
                if ask.isOpen { Expiry(at: ask.question.expires) }
            }
            if let from {
                Button { open?() } label: {
                    HStack {
                        Text(from).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        if open != nil { Text("Open").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(open == nil)
            }
            Text(ask.question.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            if let text = ask.question.text, !text.isEmpty {
                Text(text).font(.subheadline).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            state
        }
        .padding(12)
        .background(Color.orange.opacity(ask.isOpen ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(ask.isOpen ? 0.5 : 0.2)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(ask.question.asker): \(ask.question.title)")
    }

    @ViewBuilder private var state: some View {
        let choices = ask.question.choices
        switch ask.state {
        case .open where ask.question.input != nil:
            if let answerText, let input = ask.question.input {
                textAnswer(input, answerText)
            } else {
                Text("It asks for a text, which only a managed Pi takes from here.").font(.footnote).foregroundStyle(.secondary)
            }
        case .open:
            let wide = choices.count > 2 || choices.contains { $0.count > 14 }
            let layout = wide ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ForEach(Array(choices.enumerated()), id: \.offset) { i, choice in
                    Button {
                        Task { await answer(i) }
                    } label: {
                        Text(choice).fontWeight(i == 0 ? .semibold : .regular)
                            .frame(maxWidth: wide ? .infinity : CardButton.widest, minHeight: CardButton.height)
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .accessibilityLabel("Answer: \(choice)")
                }
                if let answerText {
                    Button("No answer") { Task { await answerText(nil) } }
                        .buttonStyle(.borderless).font(.footnote)
                        .accessibilityHint("Closes the question without an answer. It never means yes.")
                }
            }
        case .answering(let i):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(i < 0 ? "Checking it is still open, then answering…" : "Checking it is still open, then answering “\(Self.choice(choices, i))”…")
            }
            .font(.footnote).foregroundStyle(.secondary)
        case .answered(let i):
            Label(i < 0 ? "You answered" : "You answered “\(Self.choice(choices, i))”", systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(.green)
        case .stale(let why):
            Label(why, systemImage: "clock.badge.xmark").font(.footnote).foregroundStyle(.secondary)
        case .uncertain(let i, let why):
            Label(i < 0 ? "Nobody can say if your answer arrived: \(why)" : "Nobody can say if “\(Self.choice(choices, i))” arrived: \(why)",
                  systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(.orange)
        }
    }

    /// A field with the agent's own first text, Send, and No answer.
    private func textAnswer(_ input: Live.Input, _ send: @escaping @MainActor @Sendable (String?) async -> Void) -> some View {
        let text = Binding(get: { typed ?? input.prefill ?? "" }, set: { typed = $0 })
        return VStack(alignment: .leading, spacing: 8) {
            TextField(input.placeholder ?? "Answer", text: text, axis: .vertical)
                .lineLimit(input.lines ? 2...8 : 1...1)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                Button {
                    let words = text.wrappedValue
                    Task { await send(words) }
                } label: {
                    Text("Send").fontWeight(.semibold).frame(minHeight: CardButton.height)
                }
                .buttonStyle(.borderedProminent).tint(.orange)
                Button("No answer") { Task { await send(nil) } }
                    .buttonStyle(.borderless).font(.footnote)
                    .accessibilityHint("Closes the question without an answer. It never means yes.")
            }
        }
    }

    private static func choice(_ choices: [String], _ i: Int) -> String { choices.indices.contains(i) ? choices[i] : "?" }
}

/// Home's cards for a session whose agent's side asks: from memory only, not
/// in the widget.
struct LiveAskCards: View {
    let live: LiveDesk
    let row: AgentFeed.Row
    let open: () -> Void

    var body: some View {
        ForEach(live.asks(machine: row.machine, name: row.name)) { ask in
            LiveAskCard(ask: ask, from: "\(row.displayTitle) · \(row.place)", open: open,
                        answer: { await live.answer(ask, choice: $0) }, answerText: reply(ask))
        }
    }

    /// A managed Pi's text answer, or no answer.
    private func reply(_ ask: LiveAsk) -> (@MainActor @Sendable (String?) async -> Void)? {
        guard live.session(machine: row.machine, name: row.name)?.managed != nil else { return nil }
        let live = live
        return { await live.answer(ask, text: $0) }
    }
}

/// "4:32 left", by the machine's clock.
private struct Expiry: View {
    let at: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = Int(at.timeIntervalSince(context.date))
            Text(left > 0 ? String(format: "%d:%02d left", left / 60, left % 60) : "Expiring")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .accessibilityLabel(left > 0 ? "\(left / 60) minutes \(left % 60) seconds left to answer" : "Expiring")
        }
    }
}

/// Over the message field: a dialog only the terminal answers, the
/// questions, the tools at work, what waits, and this device's commands.
struct LivePanel: View {
    let live: Live.Snapshot
    let asks: [LiveAsk]
    let sent: [LiveOutbox.Item]
    let answer: @MainActor (LiveAsk, Int) async -> Void
    /// A managed Pi's text answer, or no answer.
    var answerText: (@MainActor @Sendable (LiveAsk, String?) async -> Void)?
    /// nil: there is no terminal (a managed Pi).
    let openTerminal: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let dialog = live.dialog {
                VStack(alignment: .leading, spacing: 8) {
                    if let openTerminal {
                        Label("A \(dialog) dialog waits in the terminal. Only the terminal can answer it.", systemImage: "hand.raised.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                        Button("Open the terminal", action: openTerminal).buttonStyle(.borderedProminent)
                    } else {
                        Label("A \(dialog) dialog waits that this app cannot answer.", systemImage: "hand.raised.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                    }
                }
                .padding(12)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            }
            ForEach(asks) { ask in
                ScrollView {
                    LiveAskCard(ask: ask, answer: { await answer(ask, $0) }, answerText: reply(ask))
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 320)
            }
            ForEach(sent) { SentLine(item: $0) }
            LiveStatus(live: live)
        }
        .padding(.horizontal, 12).padding(.top, 6)
        .frame(maxWidth: 784)
        .frame(maxWidth: .infinity)
    }

    /// A text answer where a managed Pi takes one.
    private func reply(_ ask: LiveAsk) -> (@MainActor @Sendable (String?) async -> Void)? {
        guard live.session.managed != nil, live.session.can(.answerText), let answerText else { return nil }
        return { await answerText(ask, $0) }
    }
}

/// One of this device's commands, and how it stands.
private struct SentLine: View {
    let item: LiveOutbox.Item

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            icon.frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(words)
                if let text = item.text { Text("“\(text)”").foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .font(.footnote)
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        switch item.status {
        case .sending: ProgressView().controlSize(.mini)
        case .submitted: Image(systemName: "paperplane")
        case .queued: Image(systemName: "text.line.last.and.arrowtriangle.forward")
        case .rejected: Image(systemName: "xmark.circle")
        case .uncertain: Image(systemName: "questionmark.circle")
        case .finished(let aborted): Image(systemName: aborted ? "stop.circle" : "checkmark.circle")
        case .dropped: Image(systemName: "arrow.uturn.backward.circle")
        }
    }

    private var words: String {
        switch item.status {
        case .sending: "Sending…"
        case .submitted:
            switch item.action {
            case .prompt: "Sent. It works on it."
            case .steer: "Steering: it gets this before its next model call."
            case .followUp: "Queued next: it gets this after the current work."
            case .stop: "Stopping…"
            case .answer, .answerText: "Answer sent."
            case .dismiss: "Closing the question…"
            case .setModel, .setThinking, .fork: "Asked Pi."
            case .close: "Closing…"
            }
        case .queued: item.action == .steer ? "Steering: waits for its next model call." : "Queued: waits until the current work is done."
        case .rejected(let why): "Not sent. \(why)"
        case .uncertain(let why): "Nobody can say if it arrived: \(why). Look at the page before you send it again."
        case .finished(let aborted): aborted ? "Stopped." : item.action == .stop ? "Stopped." : "Done."
        case .dropped: "Not sent: it is back in the editor of its terminal."
        }
    }

    private var color: Color {
        switch item.status {
        case .rejected, .uncertain, .dropped: .orange
        default: .secondary
        }
    }
}

/// Working or idle, the tools at work, what waits, the context.
private struct LiveStatus: View {
    let live: Live.Snapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(live.running) { tool in
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text([tool.name, tool.title].compactMap { $0 }.joined(separator: ": ")).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text("\(tool.lines) lines · \(Self.elapsed(context.date.timeIntervalSince(tool.started)))")
                            .monospacedDigit().foregroundStyle(.tertiary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Running \(tool.name) \(tool.title ?? ""), \(tool.lines) lines of output")
            }
            HStack(spacing: 8) {
                Text(state)
                if live.pending { Label("Messages wait in its queue", systemImage: "tray.full").labelStyle(.titleAndIcon) }
                if live.session.withheld { Label("Not recorded: no text", systemImage: "eye.slash") }
                Spacer(minLength: 0)
                if let context = live.contextLabel { Text(context).monospacedDigit().lineLimit(1) }
            }
            .foregroundStyle(.secondary)
        }
        .font(.caption)
    }

    private var state: String {
        switch live.session.state {
        case "detached": "Not heard from"
        case "waiting": live.working ? "Working, waits for you" : "Waits for you"
        default: live.working ? "Working" : live.aborted ? "Stopped" : "Idle"
        }
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

/// The reply as the agent writes it, before the transcript has it.
struct LiveReplyView: View {
    let text: Live.Text

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if text.skipped > 0 { Text("…").foregroundStyle(.secondary) }
            MarkdownView(blocks: Markdown.blocks(text.text))
            if !text.done {
                Label("Writing", systemImage: "ellipsis").font(.caption).foregroundStyle(.secondary)
                    .symbolEffect(.variableColor.iterative)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text.done ? "Reply: \(text.text)" : "Reply, being written: \(text.text)")
    }
}

/// Steer and Queue next while it works, Stop: only what the agent offers.
struct LiveActions: View {
    let live: Live.Snapshot
    let hasText: Bool
    let sending: Bool
    let send: (Live.Order.Kind) -> Void
    let stop: () -> Void
    @State private var confirmStop = false

    var body: some View {
        HStack(spacing: 8) {
            if hasText, case .busy(let steer, let queue) = live.offer {
                if steer {
                    Button { send(.steer) } label: { Text("Steer").fontWeight(.semibold).frame(minHeight: 30) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel("Steer")
                        .accessibilityHint(Live.steerNote)
                }
                if queue {
                    Button { send(.followUp) } label: { Text("Queue next").frame(minHeight: 30) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Queue next")
                        .accessibilityHint(Live.queueNote)
                }
            }
            if live.stops {
                Button { confirmStop = true } label: {
                    Image(systemName: "stop.circle").font(.title3).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
                .accessibilityLabel("Stop the agent")
                .accessibilityHint(live.stopNote)
                .confirmationDialog("Stop the agent?", isPresented: $confirmStop, titleVisibility: .visible) {
                    Button("Stop", role: .destructive, action: stop)
                } message: {
                    Text(live.stopNote)
                }
            }
        }
        .disabled(sending)
    }
}

extension Live.Order {
    /// What a button makes of the field's words.
    enum Kind {
        case prompt, steer, followUp

        func order(_ text: String) -> Live.Order {
            switch self {
            case .prompt: .prompt(text)
            case .steer: .steer(text)
            case .followUp: .followUp(text)
            }
        }
    }
}
