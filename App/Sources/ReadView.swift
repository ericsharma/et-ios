import ETCore
import SwiftUI

/// An agent's conversation as a page (docs/PLAN-focus.md §3.3): the owner's
/// prompts, the agent's text with headings, lists, tables and code, and the
/// tool calls folded. It lies over the terminal, which stays attached.
struct ReadView: View {
    let session: SessionController
    let page: WindowPage
    let key: LogbookKey
    private let read: ReadPage
    /// The terminal under it shows a menu.
    @State private var menu = false
    @State private var atEnd = true
    /// The page moves with what comes: it is at the end, or was there until
    /// new text came.
    @State private var follows = true
    @FocusState private var writing: Bool
    /// The Return that submits now is one with Shift or Option.
    @State private var newLine = false

    init(session: SessionController, page: WindowPage, key: LogbookKey) {
        self.session = session
        self.page = page
        self.key = key
        read = session.reader.page(key, archive: { [weak session] in session?.archiveHost() }, log: { [weak session] in session?.log.add($0) })
    }

    private var row: AgentFeed.Row? { session.row(for: page) }

    /// What the screen shows of the page.
    private struct Place: Equatable {
        var top: CGFloat
        var isEnd: Bool
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: the heights are known, so it opens at the right
                // place. Only the last turns are here.
                VStack(alignment: .leading, spacing: 22) {
                    if !read.cleared {
                        if read.hasEarlier, !read.turns.isEmpty { earlier }
                        ForEach(read.turns) { ReadTurnView(turn: $0) }
                    }
                    if let pending = read.pending { PromptBox(text: pending, time: nil).opacity(0.6) }
                    footer
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .contentMargins(.top, 14, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Place.self) { geometry in
                Place(top: geometry.visibleRect.minY, isEnd: geometry.visibleRect.maxY >= geometry.contentSize.height - 80)
            } action: { old, new in
                if atEnd != new.isEnd { atEnd = new.isEnd }
                // Only the reader goes up. New text moves the end, and the
                // keyboard moves the lower side.
                if new.isEnd { follows = true } else if new.top < old.top { follows = false }
            }
            .gesture(TwoFingerSwipe { session.switchWindow(next: $0) })
            .overlay(alignment: .bottom) {
                if !atEnd {
                    Button {
                        follows = true
                        withAnimation { proxy.scrollTo("end", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down").font(.body.weight(.semibold))
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .accessibilityLabel("Go to the end")
                }
            }
            // The first look: the start of the last answer, or the end if it
            // fits on the screen or the agent works.
            .onChange(of: read.looks, initial: true) {
                if !read.turns.isEmpty { show(proxy, animated: false) }
            }
            // News: follow it only if the reader was at the end. A finished
            // answer moves once.
            .onChange(of: read.turns.last) { old, new in
                guard let old, follows, !(old.id == new?.id && old.ended) else { return }
                show(proxy, animated: true)
            }
            .onChange(of: read.pending) { _, text in if text != nil { show(proxy, animated: true) } }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if session.state == .connected, !page.readOnly { message }
        }
        .overlay { if read.turns.isEmpty || read.cleared { empty } }
        .background(Color(Theme.background))
        .task(id: read.version) { await read.build() }
        .task(id: session.state == .connected) {
            guard session.state == .connected else { return read.transcript.stop() }
            var seconds = 0
            while !Task.isCancelled {
                let shows = page.terminal.showsMenu
                if shows != menu { withAnimation { menu = shows } }
                // Starts it, and again if the archive closed the stream.
                if seconds % 5 == 0 { read.transcript.resume(size: session.feed.transcriptBytes(key)) }
                seconds += 1
                if seconds % (read.cleared ? 3 : 10) == 0 { await session.newsInSession() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        // It finished: its question comes with the next news.
        .task(id: read.turns.last?.ended) {
            guard read.turns.last?.ended == true else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { await session.newsInSession() }
        }
        .onDisappear {
            read.transcript.stop()
            read.newVisit()
        }
    }

    /// The start of the last answer if it is finished, else the end.
    private func show(_ proxy: ScrollViewProxy, animated: Bool) {
        let turn = read.turns.last
        let text = turn?.items.last { if case .text = $0.kind { true } else { false } }?.id
        Task { @MainActor in
            // After the layout.
            try? await Task.sleep(for: .milliseconds(30))
            let start = turn?.ended == true && read.pending == nil ? text : nil
            follows = start == nil || atEnd
            withAnimation(animated ? .snappy : nil) {
                if let start { proxy.scrollTo(start, anchor: .top) } else { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private var earlier: some View {
        Button { read.showEarlier() } label: {
            HStack(spacing: 6) {
                if read.transcript.loadingEarlier { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.up") }
                Text("Show earlier")
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.plain)
        .disabled(read.transcript.loadingEarlier)
    }

    /// What the agent does now, or waits for.
    @ViewBuilder private var footer: some View {
        if menu || (row?.group == .asks && row?.ask == nil) {
            VStack(alignment: .leading, spacing: 10) {
                Label("It waits for a choice in the terminal", systemImage: "hand.raised.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Button { withAnimation(.snappy) { session.reader.terminalVisit = page.id } } label: {
                    Text("Open the terminal").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(12)
            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        } else if !read.cleared, let row, let ask = row.ask, ask.yes {
            YesButton(row: row, ask: ask, session: session)
        } else if row?.group == .working, read.turns.last?.ended == false || read.pending != nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(working).lineLimit(1).truncationMode(.middle)
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var working: String {
        guard case .tools(let tools) = read.turns.last?.items.last?.kind, let tool = tools.last, tool.output == nil else { return "Working…" }
        return "\(tool.name): \(tool.summary)"
    }

    @ViewBuilder private var empty: some View {
        if read.isNew {
            if read.pending == nil {
                ContentUnavailableView("New conversation", systemImage: "square.and.pencil", description: Text("Your next message starts it."))
            }
        } else if let error = read.transcript.error {
            ContentUnavailableView {
                Label("Can't load the page", systemImage: "exclamationmark.triangle")
            } description: { Text(error) } actions: {
                Button("Show the terminal") { session.reader.terminalVisit = page.id }.buttonStyle(.borderedProminent)
            }
        } else if read.transcript.loading {
            ProgressView()
        }
    }

    private var message: some View {
        let draft = Binding(get: { session.reader.draft(of: page) }, set: { session.reader.setDraft($0, of: page) })
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("Message", text: draft, axis: .vertical)
                .lineLimit(1...6)
                .focused($writing)
                // A real keyboard works as in the terminal: Return sends,
                // ⇧Return makes a new line, Esc stops the agent. Each Return
                // of it submits, after its press; the one on the screen makes
                // a new line and comes to neither.
                .onSubmit {
                    if !newLine { session.enter(on: page) }
                    writing = true
                    guard newLine else { return }
                    Task {
                        // The field takes no text during its submit.
                        try? await Task.sleep(for: .milliseconds(30))
                        UIResponder.typeNewLine()
                    }
                }
                .onKeyPress(keys: [.return, .escape], phases: .down) { press in
                    newLine = !press.modifiers.isDisjoint(with: [.shift, .option])
                    guard press.key == .escape else { return .ignored }
                    session.send([0x1b], to: page)
                    return .handled
                }
                // Also when the keyboard comes later: iOS reports one a moment
                // after the app first asks.
                .task(id: HardwareKeyboard.shared.isAtHand) {
                    guard HardwareKeyboard.shared.isAtHand else { return }
                    // Before the layout it has no effect.
                    try? await Task.sleep(for: .milliseconds(100))
                    writing = true
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
            if !draft.wrappedValue.isEmpty {
                Button { session.sendDraft(of: page) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(Theme.accent)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send")
            }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: 784)
        .frame(maxWidth: .infinity)
        .background(Color(Theme.background))
    }
}

/// "Yes" to the question the last answer ends with.
private struct YesButton: View {
    let row: AgentFeed.Row
    let ask: AgentFeed.Ask
    let session: SessionController
    @State private var sending = false

    var body: some View {
        Button {
            sending = true
            Task {
                _ = await session.answer(row, ask, with: "Yes")
                sending = false
            }
        } label: {
            Text("Yes").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .disabled(sending)
    }
}

private struct ReadTurnView: View {
    let turn: ReadTurn

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch turn.prompt {
            case .owner(let text): PromptBox(text: text, time: turn.time)
            case .note(let text): Label(text, systemImage: "bell").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            case nil: EmptyView()
            }
            ForEach(turn.items) { item in
                switch item.kind {
                case .text(let blocks): MarkdownView(blocks: blocks).id(item.id)
                case .tools(let tools): ToolCallsView(tools: tools).tint(.secondary)
                }
            }
            if turn.ended, let last = turn.last { CopyButton(title: "Copy answer", text: last) }
        }
    }
}

/// What the owner wrote. A long one is folded; tap to open it.
private struct PromptBox: View {
    let text: String
    let time: Date?
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).lineLimit(open ? nil : 6).frame(maxWidth: .infinity, alignment: .leading)
            if let time { Text(time, format: .dateTime.hour().minute()).font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Theme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy) { open.toggle() } }
        .copyMenu(text)
        .accessibilityLabel("You: \(text)")
    }
}

private struct CopyButton: View {
    let title: String
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            Clipboard.copy(text)
            copied = true
        } label: {
            Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.caption.weight(.medium)).foregroundStyle(copied ? Color.green : .secondary)
                .frame(minHeight: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: copied) { _, now in now }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

// MARK: - Markdown

struct MarkdownView: View {
    let blocks: [MarkdownBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                line(block).padding(.top, i == 0 ? 0 : gap(blocks[i - 1], block))
            }
        }
    }

    private func gap(_ before: MarkdownBlock, _ block: MarkdownBlock) -> CGFloat {
        if case .heading = block.kind { return 20 }
        return before.depth > 0 && block.depth > 0 ? 7 : 12
    }

    private func line(_ block: MarkdownBlock) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if block.depth > 0 {
                Text(block.marker ?? "").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 20, alignment: .trailing)
            }
            content(block).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, block.quoted ? 12 : 0)
                .overlay(alignment: .leading) {
                    if block.quoted { Capsule().fill(.secondary.opacity(0.6)).frame(width: 3) }
                }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, CGFloat(max(0, block.depth - 1)) * 24)
    }

    @ViewBuilder private func content(_ block: MarkdownBlock) -> some View {
        switch block.kind {
        case .text(let words): text(words).foregroundStyle(block.quoted ? .secondary : .primary)
        case .heading(let level, let words):
            text(words).font(level <= 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
        case .code(let code, let language): CodeBlock(code: code, language: language)
        case .table(let rows): TableBlock(rows: rows)
        case .rule: Divider()
        }
    }

    private func text(_ words: AttributedString) -> some View {
        Text(Self.styled(words)).lineSpacing(3).textSelection(.enabled)
    }

    /// `code` in a line gets a background, so it stands out from the text.
    static func styled(_ words: AttributedString) -> AttributedString {
        var words = words
        for run in words.runs where run.inlinePresentationIntent?.contains(.code) == true {
            words[run.range].backgroundColor = .white.opacity(0.1)
            words[run.range].font = .callout.monospaced()
        }
        return words
    }
}

/// Long lines scroll; Copy takes it whole.
private struct CodeBlock: View {
    let code: String
    let language: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                CopyButton(title: "Copy", text: code)
            }
            .padding(.horizontal, 10)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code).font(.footnote.monospaced()).textSelection(.enabled).fixedSize()
                    .padding(.horizontal, 10).padding(.bottom, 10)
            }
        }
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct TableBlock: View {
    let rows: [[AttributedString]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    if i > 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            AtMost(width: 220) { Text(MarkdownView.styled(cell)).font(.callout).textSelection(.enabled) }
                                .fontWeight(i == 0 ? .semibold : nil)
                                .padding(.horizontal, 10).padding(.vertical, 8)
                        }
                    }
                }
            }
        }
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// As wide as its content, up to `width`; then the text wraps.
private struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        return view.sizeThatFits(.init(width: min(view.sizeThatFits(.unspecified).width, width), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: bounds.height))
    }
}

/// Two fingers left or right: the next or the previous session, as over a
/// terminal.
struct TwoFingerSwipe: UIGestureRecognizerRepresentable {
    /// True: next.
    let action: (Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// With the scroll view's, but not with a button's: a swipe that
        /// crosses "Yes" must not press it.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .ended else { return }
        let moved = pan.translation(in: pan.view)
        if abs(moved.x) > 50, abs(moved.x) > abs(moved.y) * 1.5 { action(moved.x < 0) }
    }
}
