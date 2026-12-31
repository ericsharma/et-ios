import ETCore
import SwiftUI

/// An agent's conversation as a page (docs/PLAN-focus.md §3.3): the owner's
/// prompts, the agent's text with headings, lists, tables and code, and the
/// tool calls folded. It lies over the terminal, which stays attached.
struct ReadView<Host: PageHost>: View {
    let host: Host
    let key: LogbookKey
    private let read: ReadPage
    /// The terminal under it shows a menu.
    @State private var menu = false
    @State private var atEnd = true
    /// The page moves with what comes: it is at the end, or was there until
    /// new text came.
    @State private var follows = true
    @FocusState private var writing: Bool
    /// A fork from one of the owner's messages, before the owner says yes
    /// (plans/012).
    @State private var forkAsk: ForkAsk?
    @Environment(\.scenePhase) private var scenePhase
    /// Find (⌘F, plans/008): open when this page is on top.
    @Environment(\.findCommand) private var findCommand
    @State private var findQuery = ""
    @State private var found = TextFind.none
    /// What each text `found` looked in is: its block (or turn, for a
    /// prompt) to scroll to, its turn, and its length.
    @State private var foundTexts: [FoundText] = []
    #if os(iOS)
    /// The Return that submits now is one with Shift or Option.
    @State private var newLine = false
    #else
    @AppStorage("fontSize") private var fontSize = 13.0
    #endif

    init(host: Host, key: LogbookKey) {
        self.host = host
        self.key = key
        read = host.desk.page(key)
    }

    private var row: AgentFeed.Row? { host.row }

    /// What the page shows, once it is all there on the branch asked for.
    private var aim: Aim? {
        let transcript = read.transcript
        guard transcript.complete, transcript.onBranch else { return nil }
        return Aim(conversation: key.id, turns: transcript.turns.map(\.id))
    }

    private struct Aim: Equatable {
        let conversation: String
        let turns: [String]
    }

    /// The live session to follow while the page is on the screen and the
    /// app in front; nil: none (plans/011).
    private var liveVisit: LiveVisit? {
        guard scenePhase == .active, host.connected, let row, let session = host.liveSession else { return nil }
        return LiveVisit(machine: row.machine, instance: session.instance)
    }

    private struct LiveVisit: Equatable {
        let machine: String
        let instance: String
    }

    private struct ForkAsk: Identifiable {
        let id: String
        let plan: Live.ForkPlan
    }

    private struct FoundText {
        let id: String
        let turn: String
        let length: Int
    }

    /// Searched again when one of these changes.
    private struct FindKey: Equatable {
        let query: String
        let open: Bool
        let revision: Int
    }

    /// The session's name, also without a row (an old link).
    private var name: String { row?.name ?? String(host.page.pageID.split(separator: "/", maxSplits: 1).last ?? "") }

    /// Why a managed Pi's conversation is not loaded: the Logbook does not
    /// have it yet, or the owner said Do not record (plans/012). nil: it is.
    private var noTranscript: (title: String, text: String)? {
        guard host.isManaged else { return nil }
        let feed = host.desk.feed
        if feed.isPaused(machine: key.machine, name: name) {
            return ("Not recorded", "You said Do not record for this session, so its words are not shown here. You can still write to it.")
        }
        if !feed.hasTranscript(key) {
            return ("New conversation", "Your next message starts it. The page shows the conversation once the Logbook has it.")
        }
        return nil
    }

    /// A fork from the owner's message `turn`: offered where Pi can fork
    /// from it, and, while the page shows another branch, to say why not.
    private func forkPlan(_ turn: ReadTurn) -> Live.ForkPlan? {
        guard let live = host.live, live.session.managed != nil, live.session.can(.fork),
              case .owner(let text)? = turn.prompt else { return nil }
        let at = live.forks.firstIndex { $0.entry == turn.id }
        let elsewhere = !read.transcript.onBranch
        guard at != nil || elsewhere else { return nil }
        let before = live.forks.prefix(at ?? 0).map { Live.OwnerMessage(entry: $0.entry, text: $0.text) }
        return live.forkPlan(at: Live.OwnerMessage(entry: turn.id, text: text), before: before,
                             pageLeaf: elsewhere ? read.transcript.branch ?? "" : nil, branch: host.desk.feed.gitBranch(key))
    }

    /// Goes on in a copy of the conversation once Pi says it did; then the
    /// message is in the field, to change and send by hand. Nothing else:
    /// refused or uncertain, the field keeps what it has (Board #395).
    private func fork(_ preview: Live.ForkPreview) async {
        guard let row, let session = host.liveSession else { return }
        let desk = host.desk, page = host.page, live = desk.feed.live
        let setting = await live.change(.fork(entry: preview.entry), of: session, on: row.machine)
        guard setting.status == .done else {
            // The bar under the page says why while it has the setting.
            if live.setting(machine: row.machine, name: row.name) != setting, let note = setting.note { desk.flash(note) }
            return
        }
        live.forgetSetting(of: session)
        // The page goes to the fork first, so the field is for it.
        await live.reload(row.machine)
        desk.rerank()
        desk.reader.change(page) {
            $0.confirmMove()
            $0.text = MessageDraft.adding(preview.draft, to: $0.text)
        }
        desk.flash("Forked. The original stays as it was. Your message is in the field: change it, then send it.")
    }

    /// Where this conversation came from, and where it went on.
    @ViewBuilder private var forkLinks: some View {
        let list = host.desk.feed.live.managed(on: key.machine)
        let source = host.live?.source ?? list?.session(id: key.sessionId)?.source
        let forks = list?.forks(of: key.sessionId) ?? []
        if source != nil || !forks.isEmpty {
            ManagedForkLinks(source: source, forks: forks) { id in
                host.desk.openTranscript(LogbookKey(machine: key.machine, sessionId: id), of: name)
            }
        }
    }

    /// The reply as it is written, until the transcript has it.
    private var liveReply: Live.Text? {
        guard !read.cleared, let live = host.live else { return nil }
        let turns = read.transcript.turns.suffix(3)
        let entries = Set(turns.flatMap { turn in turn.parts.compactMap { if case .text(let id, _) = $0 { id } else { nil } } })
        return live.liveReply(entries: entries, lastReply: turns.last?.reply)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: the heights are known, so it opens at the right
                // place. Only the last turns are here.
                VStack(alignment: .leading, spacing: 22) {
                    if host.isManaged { forkLinks }
                    // Not loaded: none of a session that is not recorded.
                    if !read.cleared, noTranscript == nil {
                        if read.hasEarlier, !read.turns.isEmpty { earlier }
                        ForEach(read.turns) { turn in
                            // A view-only window forks nothing (plans/007).
                            let plan = host.takesText ? forkPlan(turn) : nil
                            ReadTurnView(turn: turn, fork: plan.map { plan in { forkAsk = ForkAsk(id: turn.id, plan: plan) } })
                                .id(turn.id)
                        }
                    }
                    if let pending = read.pending { PromptBox(text: pending, time: nil).opacity(0.6) }
                    if let liveReply { LiveReplyView(text: liveReply) }
                    footer
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .contentMargins(.top, 14, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .environment(\.findWords, findWords)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let findCommand, findCommand.isOpen {
                    FindBar(command: findCommand, query: $findQuery, position: found.position, hasMatches: found.current != nil) { next in
                        if next { found.next() } else { found.previous() }
                        showMatch(proxy)
                    }
                }
            }
            // New words: the newest match. New text from the agent: the
            // matches again, from the same text on.
            .task(id: FindKey(query: findQuery, open: findCommand?.isOpen == true, revision: read.transcript.revision)) {
                guard findCommand?.isOpen == true, !findQuery.isEmpty else {
                    found = .none
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                let again = found.query == findQuery ? found.currentMatch?.text : nil
                search()
                if let again { found.select(from: again) } else { showMatch(proxy) }
            }
            .onChange(of: findCommand?.isOpen) { _, open in if open != true { findQuery = "" } }
            .onScrollGeometryChange(for: ScrollPlace.self) { geometry in
                ScrollPlace(top: geometry.visibleRect.minY, bottom: geometry.visibleRect.maxY, height: geometry.contentSize.height)
            } action: { old, new in
                if atEnd != new.isEnd { atEnd = new.isEnd }
                follows = new.follows(follows, from: old)
            }
            #if os(iOS)
            .gesture(TwoFingerSwipe { host.swipe(next: $0) })
            #endif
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
            .onChange(of: liveReply?.text) { _, text in
                if text != nil, follows { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                unsentNotice
                // View only: they show, and answer nothing (plans/007).
                if let live = host.live, live.session.managed != nil { managedBar(live).disabled(!host.takesText) }
                if let live = host.live, let row { livePanel(live, row).disabled(!host.takesText) }
                if host.isManaged, host.liveSession == nil {
                    // It does not run: Resume, on a tap only (plans/012).
                    endedBar
                } else if host.connected, host.takesText, host.live?.session.can.isEmpty != true {
                    // View only: it can watch, not send.
                    message
                }
            }
            .background(Color(Theme.background))
        }
        .overlay { if read.turns.isEmpty || read.cleared || noTranscript != nil { empty } }
        .sheet(item: $forkAsk) { ask in
            ForkSheet(plan: ask.plan) { await fork($0) }
        }
        // An ended managed Pi: whether it can be resumed.
        .task(id: host.isManaged && host.liveSession == nil) {
            if host.isManaged, host.liveSession == nil { await host.desk.feed.live.reload(key.machine) }
        }
        .background(Color(Theme.background))
        #if os(macOS)
        // View → Bigger and Smaller are for the page too.
        .environment(\.pageFonts, PageFonts(size: fontSize + 1))
        #endif
        .task(id: read.version) { await read.build() }
        // Only while it is on the screen, with the app in front: the next
        // follow goes on where this one was, or from a new snapshot.
        .task(id: liveVisit) {
            guard let liveVisit else { return }
            await host.desk.feed.live.follow(machine: liveVisit.machine, instance: liveVisit.instance)
        }
        // Pi: the branch it is at, also after /tree with no new line.
        .onChange(of: host.desk.feed.branch(key), initial: true) { _, leaf in read.transcript.select(leaf: leaf) }
        // The message goes to this conversation and branch, or the owner
        // says so.
        .onChange(of: aim, initial: true) {
            guard let aim else { return }
            host.desk.reader.change(host.page) { $0.aim(conversation: aim.conversation, turns: aim.turns) }
        }
        .task(id: host.connected) {
            guard host.connected else { return read.transcript.stop() }
            var seconds = 0
            while !Task.isCancelled {
                let shows = host.showsMenu
                if shows != menu { withAnimation { menu = shows } }
                // Starts it, and again if the archive closed the stream. Not
                // a managed Pi's that the Logbook does not have or record.
                if seconds % 5 == 0, noTranscript == nil { read.transcript.resume(size: host.desk.feed.transcriptBytes(key)) }
                seconds += 1
                if seconds % (read.cleared ? 3 : 10) == 0 { await host.desk.newsInSession() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        // It finished: its question comes with the next news.
        .task(id: read.turns.last?.ended) {
            guard read.turns.last?.ended == true else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { await host.desk.newsInSession() }
        }
        .onDisappear {
            read.transcript.stop()
            read.newVisit()
        }
    }

    /// What Find marks, while its bar is open.
    private var findWords: FindWords? {
        guard findCommand?.isOpen == true, !found.query.isEmpty else { return nil }
        return FindWords(query: found.query, current: found.currentMatch.map { foundTexts[$0.text].id })
    }

    /// The owner's prompts and the agent's text of the conversation as
    /// loaded, on the branch the page shows (not the tool calls).
    private func search() {
        var texts: [String] = [], about: [FoundText] = []
        if read.transcript.onBranch, !read.cleared {
            for turn in read.transcript.turns {
                if turn.id != Transcript.leadingTurnID, case .owner(let text) = PromptText(turn.prompt) {
                    texts.append(text)
                    about.append(FoundText(id: turn.id, turn: turn.id, length: (text as NSString).length))
                }
                for part in turn.parts {
                    guard case .text(let id, let text) = part else { continue }
                    texts.append(text)
                    about.append(FoundText(id: id, turn: turn.id, length: (text as NSString).length))
                }
            }
        }
        foundTexts = about
        found = TextFind(findQuery, in: texts, start: .last)
    }

    /// To the current match: its turn drawn if it is earlier than the page,
    /// its block where the match is about the same height on the screen as
    /// in the block, so a long block shows it too.
    private func showMatch(_ proxy: ScrollViewProxy) {
        guard let match = found.currentMatch, foundTexts.indices.contains(match.text) else { return }
        let text = foundTexts[match.text]
        follows = false
        read.reveal(text.turn)
        Task { @MainActor in
            // After `build` draws it, and the layout.
            for _ in 0..<20 where !read.turns.contains(where: { $0.id == text.turn }) {
                try? await Task.sleep(for: .milliseconds(50))
            }
            try? await Task.sleep(for: .milliseconds(30))
            let height = min(max(Double(match.location) / Double(max(text.length, 1)), 0.1), 0.9)
            withAnimation(.snappy) { proxy.scrollTo(text.id, anchor: UnitPoint(x: 0.5, y: height)) }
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
        // A live agent's dialog, questions and tools are over the field.
        let live = host.live
        if live == nil, host.hasTerminalBelow, menu || row?.atPrompt == true {
            VStack(alignment: .leading, spacing: 10) {
                Label("It waits for a choice in the terminal", systemImage: "hand.raised.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Button { withAnimation(.snappy) { host.openTerminal() } } label: {
                    Text("Open the terminal").fontWeight(.semibold).frame(maxWidth: CardButton.widest, minHeight: CardButton.height)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(12)
            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        } else if !read.cleared, host.takesText, let row, let ask = row.ask, ask.yes, live.map({ $0.offer == .send }) ?? true {
            YesButton { _ = await host.desk.answer(row, ask, with: "Yes") }
        } else if live == nil, row?.group == .working, read.turns.last?.ended == false || read.pending != nil {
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
        if let none = noTranscript {
            // Not over the first message and its reply.
            if read.pending == nil, liveReply == nil {
                ContentUnavailableView(none.title, systemImage: "square.and.pencil", description: Text(none.text))
            }
        } else if read.isNew {
            if read.pending == nil {
                ContentUnavailableView("New conversation", systemImage: "square.and.pencil", description: Text("Your next message starts it."))
            }
        } else if let error = read.transcript.error {
            ContentUnavailableView {
                Label("Can't load the page", systemImage: "exclamationmark.triangle")
            } description: { Text(error) } actions: {
                if host.hasTerminalBelow {
                    Button("Show the terminal") { host.openTerminal() }.buttonStyle(.borderedProminent)
                }
            }
        } else if read.transcript.loading {
            ProgressView()
        }
    }

    /// Also when the session has ended: its text can still be copied.
    @ViewBuilder private var unsentNotice: some View {
        let field = host.desk.reader.field(of: host.page)
        if let unsent = field.unsent {
            UnsentNotice(field: field, unsent: unsent, again: host.connected && host.takesText ? { host.sendAgain(key) } : nil) {
                host.desk.reader.change(host.page) { $0.forget() }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        if field.moved {
            Label("Written before the session moved to another conversation or branch. Check it before you send it here.",
                  systemImage: "arrow.triangle.branch")
                .font(.footnote).foregroundStyle(.orange)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
    }

    private func livePanel(_ live: Live.Snapshot, _ row: AgentFeed.Row) -> some View {
        let desk = host.desk.feed.live
        return LivePanel(live: live, asks: desk.asks(machine: row.machine, name: row.name),
                         sent: desk.outbox(machine: row.machine, name: row.name)?.shown() ?? [],
                         answer: { await desk.answer($0, choice: $1) },
                         answerText: { await desk.answer($0, text: $1) },
                         openTerminal: host.hasTerminalBelow ? { withAnimation(.snappy) { host.openTerminal() } } : nil)
    }

    /// A managed Pi's model, thinking level and usage (plans/012).
    private func managedBar(_ live: Live.Snapshot) -> some View {
        let desk = host.desk.feed.live, machine = live.machine, session = live.session
        return ManagedBar(live: live, setting: desk.setting(machine: machine, name: session.name),
                          change: { _ = await desk.change($0, of: session, on: machine) },
                          forget: { desk.forgetSetting(of: session) })
            .padding(.horizontal, 16).padding(.top, 6)
            .frame(maxWidth: 784)
            .frame(maxWidth: .infinity)
    }

    /// How it ended, and Resume where etd says it can.
    private var endedBar: some View {
        let managed = host.desk.feed.live.managedSession(machine: key.machine, name: name)
        let this = host.desk.feed.live.managed(on: key.machine)?.session(id: key.sessionId) ?? managed
        let desk = host.desk, machine = key.machine
        var resume: (@MainActor () async -> Void)?
        if let this, this.resumable, host.takesText {
            let sessionId = this.sessionId
            resume = {
                if let name = await desk.resumeManaged(machine: machine, sessionId: sessionId) { desk.show(machine: machine, name: name) }
            }
        }
        let ended: String = row?.ended ?? this?.endedNote ?? "This managed Pi does not run now."
        return ManagedEndedBar(ended: ended, resume: resume)
    }

    /// While a live agent works: what Steer and Queue next do; when it takes
    /// nothing from here, why.
    @ViewBuilder private func liveNote(_ live: Live.Snapshot) -> some View {
        let words: String? = switch live.offer {
        case .busy(let steer, let queue): [steer ? Live.steerNote : nil, queue ? Live.queueNote : nil].compactMap { $0 }.joined(separator: "\n")
        case .none(let why): why
        case .send: nil
        }
        if let words, !host.draft.isEmpty {
            Text(words).font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 4)
                .frame(maxWidth: .infinity)
        }
    }

    private var message: some View {
        let sending = host.desk.reader.field(of: host.page).sending != nil
        let draft = Binding(get: { host.draft }, set: { host.desk.reader.setDraft($0, of: host.page) })
        let live = host.live
        // While it works, Steer and Queue next say when it goes.
        let sends = live.map { if case .send = $0.offer { true } else { false } } ?? true
        return VStack(spacing: 0) {
            if let live { liveNote(live) }
            HStack(alignment: .bottom, spacing: 8) {
                field(draft)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                if let live {
                    LiveActions(live: live, hasText: !draft.wrappedValue.isEmpty, sending: sending,
                                send: { host.sendLive($0.order, key) }, stop: { host.stopLive() })
                        .padding(.vertical, 4)
                }
                if sends, !draft.wrappedValue.isEmpty {
                    Button { host.send(key) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(Theme.accent)
                            .opacity(sending ? 0 : 1)
                            .overlay { if sending { ProgressView().controlSize(.small) } }
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .disabled(sending)
                    .accessibilityLabel(sending ? "Sending" : "Send")
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: 784)
            .frame(maxWidth: .infinity)
        }
        .background(Color(Theme.background))
    }

    /// A real keyboard works as in the terminal: Return sends, ⇧Return makes
    /// a new line, Esc stops the agent.
    private func field(_ draft: Binding<String>) -> some View {
        let field = TextField("Message", text: draft, axis: .vertical)
            .lineLimit(1...6)
            .focused($writing)
        #if os(iOS)
        // Each Return of that keyboard submits, after its press; the one on
        // the screen makes a new line and comes to neither.
        return field
            .onSubmit {
                if !newLine { host.enter(key) }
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
                host.interrupt()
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
        #else
        return field
            .textFieldStyle(.plain)
            .font(PageFonts(size: fontSize + 1).body)
            .returnSends { host.enter(key) }
            .onKeyPress(.escape) {
                host.interrupt()
                return .handled
            }
            .takesKeys($writing)
        #endif
    }
}

/// "Yes" to the question the last answer ends with.
private struct YesButton: View {
    let send: @MainActor () async -> Void
    @State private var sending = false

    var body: some View {
        Button {
            sending = true
            Task {
                await send()
                sending = false
            }
        } label: {
            Text("Yes").fontWeight(.semibold).frame(maxWidth: CardButton.widest, minHeight: CardButton.height + 2)
        }
        .buttonStyle(.borderedProminent)
        .disabled(sending)
    }
}

private struct ReadTurnView: View {
    let turn: ReadTurn
    /// A managed Pi forks from this message (plans/012).
    var fork: (() -> Void)?
    @Environment(\.findWords) private var findWords

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch turn.prompt {
            case .owner(let text):
                PromptBox(text: text, time: turn.time)
                    .environment(\.findWords, findWords?.at(turn.id))
                if let fork {
                    Button(action: fork) {
                        Label("Fork from here…", systemImage: "arrow.triangle.branch")
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            .frame(minHeight: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, -8)
                    .accessibilityHint("Shows what a fork keeps and shares. Nothing is sent.")
                }
            case .note(let text): Label(text, systemImage: "bell").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            case nil: EmptyView()
            }
            ForEach(turn.items) { item in
                switch item.kind {
                case .text(let blocks): MarkdownView(blocks: blocks).id(item.id).environment(\.findWords, findWords?.at(item.id))
                case .tools(let tools): ToolCallsView(tools: tools).tint(.secondary)
                case .mark(let mark): MarkLine(mark: mark).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if turn.ended, let last = turn.last { CopyButton(title: "Copy answer", text: last) }
        }
    }
}

/// A stop, a compaction or a gap, on one quiet line.
private struct MarkLine: View {
    let mark: Transcript.Mark

    var body: some View {
        switch mark {
        case .interrupted: Label("Stopped", systemImage: "stop.circle")
        case .compacted: Label("Compacted: the conversation goes on from a summary", systemImage: "rectangle.compress.vertical")
        case .gap: Label("Not recorded here", systemImage: "ellipsis")
        }
    }
}

/// What the owner wrote. A long one is folded; tap to open it.
private struct PromptBox: View {
    let text: String
    let time: Date?
    @State private var open = false
    @Environment(\.pageFonts) private var fonts
    @Environment(\.findWords) private var findWords

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // A match opens it, so the match shows.
            Text(findWords?.mark(text) ?? AttributedString(text)).font(fonts.body).lineLimit(open || findWords?.here == true ? nil : 6)
                .frame(maxWidth: .infinity, alignment: .leading)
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

/// The fonts of a page. On iOS the text styles, which follow the owner's text
/// size. The Mac's are small and fixed, so there the page has a size.
struct PageFonts {
    #if os(iOS)
    var body: Font { .body }
    func heading(_ level: Int) -> Font { level <= 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline }
    var cell: Font { .callout }
    var word: Font { .callout.monospaced() }
    var code: Font { .footnote.monospaced() }
    #else
    var size: CGFloat = 14
    var body: Font { .system(size: size) }
    func heading(_ level: Int) -> Font { .system(size: size + (level <= 1 ? 5 : level == 2 ? 2 : 0), weight: .bold) }
    var cell: Font { .system(size: size - 1) }
    var word: Font { .system(size: size - 1, design: .monospaced) }
    var code: Font { .system(size: size - 2, design: .monospaced) }
    #endif
}

extension EnvironmentValues {
    @Entry var pageFonts = PageFonts()
}

struct MarkdownView: View {
    let blocks: [MarkdownBlock]
    @Environment(\.pageFonts) private var fonts
    @Environment(\.findWords) private var findWords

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
        .font(fonts.body)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, CGFloat(max(0, block.depth - 1)) * 24)
    }

    @ViewBuilder private func content(_ block: MarkdownBlock) -> some View {
        switch block.kind {
        case .text(let words): text(words).foregroundStyle(block.quoted ? .secondary : .primary)
        case .heading(let level, let words):
            text(words).font(fonts.heading(level))
        case .code(let code, let language): CodeBlock(code: code, language: language)
        case .table(let rows): TableBlock(rows: rows)
        case .rule: Divider()
        }
    }

    private func text(_ words: AttributedString) -> some View {
        Text(Self.styled(words, fonts, find: findWords)).lineSpacing(3).textSelection(.enabled)
    }

    /// `code` in a line gets a background, so it stands out from the text;
    /// Find's matches get theirs.
    static func styled(_ words: AttributedString, _ fonts: PageFonts, find: FindWords? = nil) -> AttributedString {
        var words = words
        for run in words.runs where run.inlinePresentationIntent?.contains(.code) == true {
            words[run.range].backgroundColor = .white.opacity(0.1)
            words[run.range].font = fonts.word
        }
        return find?.mark(words) ?? words
    }
}

/// Long lines scroll; Copy takes it whole.
private struct CodeBlock: View {
    let code: String
    let language: String?
    @Environment(\.pageFonts) private var fonts
    @Environment(\.findWords) private var findWords

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                CopyButton(title: "Copy", text: code)
            }
            .padding(.horizontal, 10)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(findWords?.mark(code) ?? AttributedString(code)).font(fonts.code).textSelection(.enabled).fixedSize()
                    .padding(.horizontal, 10).padding(.bottom, 10)
            }
        }
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct TableBlock: View {
    let rows: [[AttributedString]]
    @Environment(\.pageFonts) private var fonts
    @Environment(\.findWords) private var findWords

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    if i > 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            AtMost(width: 220) { Text(MarkdownView.styled(cell, fonts, find: findWords)).font(fonts.cell).textSelection(.enabled) }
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
