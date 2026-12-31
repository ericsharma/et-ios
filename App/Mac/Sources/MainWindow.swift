import EtLink
import ETCore
import SwiftUI

/// One window: the sessions on the left, ranked (docs/PLAN-focus.md D7), the
/// selected one on the right: an agent as a page, or its terminal.
struct MainWindow: View {
    @Environment(Fleet.self) private var fleet
    @Environment(Setup.self) private var setup
    @Environment(Agents.self) private var agents
    /// It is the front window.
    @Environment(\.appearsActive) private var inFront
    @State private var selection: SessionRef?
    @State private var showsStart = false
    /// The + sheet shows its other form: a machine, a folder and a command.
    @State private var startsOther = false
    /// What the next agent must do. It stays when the sheet closes, until
    /// that agent starts.
    @State private var firstPrompt = Dictation()
    @State private var messaging: SessionRef?
    @State private var renaming: SessionRef?
    @State private var newName = ""
    @State private var ending: SessionRef?
    /// A managed session to close (plans/012).
    @State private var closing: SessionRef?
    @State private var moving: MoveTarget?
    @State private var nicknaming: NicknameTarget?
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var voice = VoiceInput()
    /// ⌘⇧] goes through the list as it was at the first step: a session it
    /// leaves is "Seen" then, and moves.
    @State private var walk: (order: [SessionRef], at: SessionRef)?
    @AppStorage(Sidebar.byMachineKey) private var byMachine = false
    /// Find (Edit → Find, ⌘F; plans/008) in the selected session's page or
    /// terminal.
    @State private var find = FindCommand()

    init(initial: SessionRef?) {
        _selection = State(initialValue: initial)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar(selection: $selection, act: act, renameMachine: { nicknaming = .machine($0) })
                .navigationSplitViewColumnWidth(min: 250, ideal: 310, max: 440)
        } detail: {
            detail
        }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .sheet(isPresented: $showsStart) {
            StartSheet(desk: fleet, agents: agents, prompt: firstPrompt, machine: selection?.machine ?? fleet.hubName, other: $startsOther) {
                selection = SessionRef(machine: $0, name: $1)
            }
        }
        .sheet(item: Binding(get: { fleet.watchRequest }, set: { fleet.watchRequest = $0 })) { WatchSheet(request: $0, desk: fleet) }
        .sheet(item: $messaging) { ref in
            BoardComposeSheet(title: "To \(fleet.feed.row(machine: ref.machine, name: ref.name)?.displayTitle ?? ref.name)") {
                await fleet.message(machine: ref.machine, name: ref.name, $0)
            }
        }
        .alert("Rename on \(renaming?.machine ?? "machine")", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let ref = renaming { fleet.rename(ref, to: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every device sees the new name.")
        }
        .nicknameAlert($nicknaming)
        .lostMessageAlert(fleet.reader, isFront: inFront)
        .sheet(item: $moving) { target in
            MoveSheet(target: target, machines: fleet.machines.map(\.name).filter { $0 != target.machine }) {
                try await fleet.run($0, on: $1)
            }
        }
        .confirmationDialog("End \(ending?.name ?? "")?", isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } })) {
            Button("End Session", role: .destructive) { if let ref = ending { fleet.end(ref) } }
        } message: {
            Text("This stops the program in \(ending?.name ?? "the session") on \(ending?.machine ?? "its machine").")
        }
        .confirmationDialog("Close this managed Pi?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } })) {
            Button("Close", role: .destructive) { if let ref = closing { fleet.closeManaged(machine: ref.machine, name: ref.name) } }
        } message: {
            Text(ManagedWords.close)
        }
        .overlay(alignment: .bottom) {
            if let notice = fleet.notice {
                Text(notice)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    // Over the message field and the buttons.
                    .padding(.bottom, selection == nil ? 16 : 130)
                    .transition(.opacity)
            }
        }
        .animation(.default, value: fleet.notice)
        // No session selected, or the window closed: the bubble and the mic
        // button are gone, so the mic stops too. Its words go to the session
        // they were said for, as after a click on stop.
        .onChange(of: selection == nil) { _, none in
            if none { Task { await voice.finish() } }
        }
        .onDisappear { Task { await voice.finish() } }
        .onChange(of: fleet.requestedRef, initial: true) { takeRequest() }
        .onChange(of: fleet.newAgentRequested, initial: true) { takeNewAgent() }
        .onChange(of: inFront) {
            takeRequest()
            takeNewAgent()
        }
        .onChange(of: selection) { find.close() }
        .focusedSceneValue(\.windowActions, WindowActions(
            selection: selection,
            start: start(other:),
            act: { if let ref = selection { act($0, ref) } },
            renameMachine: { if let ref = selection { nicknaming = .machine(ref.machine) } },
            step: step,
            open: { selection = $0 },
            find: { find.ask($0) }
        ))
    }

    private var row: AgentFeed.Row? { selection.flatMap { fleet.feed.row(machine: $0.machine, name: $0.name) } }

    private var title: String {
        guard let selection else { return "E.T." }
        return row?.displayTitle ?? Nicknames.shared.session(machine: selection.machine, name: selection.name)
    }

    private var subtitle: String {
        guard let selection else { return fleet.phase == .ready ? fleet.feed.headline : "" }
        let place = row?.place ?? Nicknames.shared.machine(selection.machine)
        return Live.isManaged(selection.name) ? place + " · managed, no terminal" : place
    }

    @ViewBuilder private var detail: some View {
        if setup.stage != .done {
            SetupView()
        } else {
            VStack(spacing: 0) {
                if let next = nextAsking {
                    NextBar(row: next) { selection = SessionRef(next) }
                }
                if selection != nil {
                    TerminalScreen(selection: $selection, voice: voice, step: step) { newAgent }
                        .environment(\.findCommand, find)
                        .id(selection)
                } else {
                    Placeholder().toolbar { ToolbarItem(placement: .primaryAction) { newAgent } }
                }
            }
            .animation(.snappy, value: nextAsking?.id)
        }
    }

    private var newAgent: some View {
        Button { start(other: false) } label: { Label("New Agent", systemImage: "plus") }
            .help("New Agent (⌘T)")
            .disabled(fleet.phase != .ready)
    }

    private func start(other: Bool) {
        firstPrompt.names = fleet.spokenNames
        startsOther = other
        showsStart = true
    }

    /// The agent that waits, where the sidebar does not have its question.
    private var nextAsking: AgentFeed.Row? {
        guard columns == .detailOnly || byMachine else { return nil }
        return fleet.feed.rows.first { $0.group == .asks && SessionRef($0) != selection }
    }

    private func act(_ action: SessionAction, _ ref: SessionRef) {
        switch action {
        case .page: withAnimation(.snappy) { fleet.terminals[ref]?.visit?.toggle() }
        case .message: messaging = ref
        case .rename: nicknaming = .session(ref)
        case .renameOnMachine:
            newName = ref.name
            renaming = ref
        case .move: moving = MoveTarget(machine: ref.machine, name: ref.name)
        // A managed session has no terminal to end: it closes (plans/012).
        case .end: if Live.isManaged(ref.name) { closing = ref } else { ending = ref }
        case .close: closing = ref
        }
    }

    /// The menu bar's New Agent…, in the front window.
    private func takeNewAgent() {
        guard inFront, fleet.newAgentRequested else { return }
        fleet.newAgentRequested = false
        start(other: false)
    }

    /// Only the front window, also when it comes to the front a moment later.
    private func takeRequest() {
        guard inFront, let ref = fleet.requestedRef else { return }
        selection = ref
        fleet.requestedRef = nil
    }

    /// Next / previous session (⌘⇧] / ⌘⇧[, a swipe), wrapping.
    private func step(_ by: Int) {
        let order = (walk?.at == selection ? walk?.order : nil)
            ?? fleet.feed.listed(by: byMachine ? fleet.machines : nil).map(SessionRef.init)
        // A managed Pi has no manymux session, but a page (plans/012).
        let all = order.filter { fleet.info(for: $0) != nil || Live.isManaged($0.name) }
        guard !all.isEmpty else { return }
        let i = selection.flatMap { all.firstIndex(of: $0) } ?? (by > 0 ? -1 : 0)
        let next = all[(i + by + all.count) % all.count]
        walk = (all, next)
        selection = next
    }
}

/// What the menu of a session asks its window for.
enum SessionAction { case page, message, rename, renameOnMachine, move, end, close }

/// What the menus act on: the front window's selection and sheets.
struct WindowActions {
    var selection: SessionRef?
    /// Opens the + sheet; true: its other form.
    var start: (Bool) -> Void
    /// On the selection.
    var act: (SessionAction) -> Void
    var renameMachine: () -> Void
    var step: (Int) -> Void
    var open: (SessionRef) -> Void
    /// Find in the page or the terminal.
    var find: (FindCommand.Ask) -> Void
}

extension FocusedValues {
    @Entry var windowActions: WindowActions?
}

// MARK: - Connection

/// The connection's state, under the sidebar.
struct StatusLine: View {
    @Environment(Fleet.self) private var fleet

    var body: some View {
        HStack(spacing: 6) {
            switch fleet.phase {
            case .unpaired:
                Image(systemName: "link.badge.plus").foregroundStyle(.secondary)
                Text("Not paired")
            case .connecting(let text):
                ProgressView().controlSize(.small)
                Text(text)
            case .ready:
                Circle().fill(.green).frame(width: 7, height: 7)
                Text(fleet.hubName.map { "Connected via \($0)" } ?? "Connected")
            case .failed(let error):
                Circle().fill(.red).frame(width: 7, height: 7)
                Text(error).lineLimit(2)
                Spacer()
                Button("Retry") { fleet.connect() }.controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

struct Placeholder: View {
    @Environment(Fleet.self) private var fleet

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "terminal").font(.system(size: 40)).foregroundStyle(.tertiary)
            switch fleet.phase {
            case .ready:
                Text("Pick a session, or start an agent with ⌘T").foregroundStyle(.secondary)
            case .connecting(let text):
                Text(text).foregroundStyle(.secondary)
            case .failed(let error):
                Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Retry") { fleet.connect() }
            case .unpaired:
                EmptyView()
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Terminal

/// The selected session: attached while shown. An agent's page lies over its
/// terminal (docs/PLAN-focus.md §3.3).
struct TerminalScreen<NewAgent: View>: View {
    @Environment(Fleet.self) private var fleet
    @Environment(\.openWindow) private var openWindow
    @Binding var selection: SessionRef?
    let voice: VoiceInput
    /// A view-only window (plans/007): no input bar, and nothing reaches the session.
    var viewOnly = false
    /// Next / previous session, for a horizontal swipe.
    let step: (Int) -> Void
    /// The window's + button. It is here so that it stays the last one: the
    /// page's button comes and goes.
    @ViewBuilder let newAgent: NewAgent
    @State private var visit: SessionVisit?
    @Environment(\.findCommand) private var find
    /// Copilot over this session (plans/007): its steps from the Logbook.
    #if DEBUG
    @State private var copilot = DebugHooks.copilot
    #else
    @State private var copilot = false
    #endif

    var body: some View {
        let reading = visit?.isReading ?? false
        VStack(spacing: 0) {
            if let selection { TerminalAgentStrip(ref: selection) }
            ZStack {
                Color(nsColor: Theme.background)
                if let visit {
                    // It stays under the page: attached, and at the right size.
                    if visit.hasTerminal, !visit.isManaged {
                        TerminalPane(visit: visit, takesKeys: !reading)
                            // Another terminal needs its own container.
                            .id(ObjectIdentifier(visit.terminal))
                    }
                    if reading, let key = visit.transcript {
                        ReadView(host: visit, key: key).id(key)
                            .background { PasteKey(visit: visit) }
                            .dropDestination(for: URL.self) { urls, _ in
                                let files = urls.filter(\.isFileURL)
                                if !files.isEmpty { visit.send(files) }
                                return !files.isEmpty
                            }
                            .transition(.opacity)
                    }
                    if visit.isManaged {
                        // No terminal under its page (plans/012).
                        if !reading {
                            let ref = visit.page
                            let newest = fleet.logbook.newest(machine: ref.machine, mmSession: ref.name)
                            ManagedNoPage(row: visit.row, openLogbook: newest.map { session in { fleet.openTranscript(session.key, of: ref.name) } })
                        }
                    } else if visit.hasTerminal {
                        overlay(for: visit.terminal, reading: reading)
                        // Over the terminal, so it keeps its size.
                        if let find, find.isOpen, !reading {
                            VStack {
                                TerminalFind(command: find, view: visit.terminal.view)
                                Spacer()
                            }
                        }
                    } else if !reading {
                        Banner(text: "Another window shows this terminal", button: "Show Here") { visit.takeTerminal() }
                    }
                    TerminalSends(ref: visit.page)
                    ListeningBubble(visit: visit, voice: voice)
                    // Over the terminal, which stays attached and at its size.
                    if copilot {
                        CopilotView(desk: fleet, page: visit.page, close: { withAnimation(.snappy) { copilot = false } })
                            .environment(\.findCommand, find)
                            .transition(.opacity)
                    }
                }
            }
            .environment(\.colorScheme, .dark)
            if let visit, !copilot {
                if visit.viewOnly {
                    ViewOnlyBar { openWindow(value: visit.page) }
                } else {
                    InputBar(visit: visit, voice: voice)
                }
            }
        }
        .toolbar {
            // It drafts into the session: not in a view-only window, not for
            // a managed Pi (no terminal to type into).
            if let visit, visit.transcript != nil, !visit.isManaged, !visit.viewOnly {
                ToolbarItem(placement: .primaryAction) {
                    Button { withAnimation(.snappy) { copilot.toggle() } } label: {
                        Label(copilot ? "Close Copilot" : "Copilot", systemImage: "sparkles")
                    }
                    .help(copilot ? "Close Copilot" : "Copilot: summarize the steps, ask about them, or draft the next prompt")
                }
            }
            if let visit, visit.transcript != nil, !visit.isManaged {
                ToolbarItem(placement: .primaryAction) {
                    Button { withAnimation(.snappy) { visit.toggle() } } label: {
                        Label(reading ? "Show Terminal" : "Show Page", systemImage: reading ? "terminal" : "doc.plaintext")
                    }
                    .help(reading ? "Show the terminal (⌘R)" : "Show as a page (⌘R)")
                }
            }
            ToolbarItem(placement: .primaryAction) { newAgent }
        }
        .onAppear { show() }
        .onDisappear { visit?.end() }
        // The page or the terminal: each its own Find.
        .onChange(of: reading) { find?.close() }
        .onChange(of: visit?.row?.transcript) { _, key in visit?.take(key) }
        .onChange(of: visit?.draft) { visit?.wake() }
        .onChange(of: visit?.terminalIsFree) { _, free in if free == true { visit?.takeTerminal() } }
        .task(id: [visit.map(ObjectIdentifier.init), visit?.transcript, fleet.phase == .ready] as [AnyHashable]) { await visit?.follow() }
        // `exit`, then a new session of the same name: the selection stays the
        // same, so nothing else replaces the ended terminal.
        .onChange(of: selection.flatMap { fleet.info(for: $0)?.started }) { _, started in
            if started != nil, case .ended? = visit?.terminal.status { show() }
        }
        // A rename from the menu or another client: keep showing it.
        .onChange(of: visit?.page) { _, ref in
            if let ref, ref != selection { selection = ref }
        }
        .onChange(of: fleet.phase) { _, phase in
            if phase == .ready, let terminal = visit?.terminal, !terminal.isAttached, terminal.status != .ended(0) { fleet.reattach(terminal) }
        }
    }

    private func show() {
        guard let selection else { return }
        let new = SessionVisit(selection, desk: fleet, viewOnly: viewOnly)
        new.terminal.view.onSwipe = step
        visit = new
    }

    @ViewBuilder private func overlay(for terminal: SessionTerminal, reading: Bool) -> some View {
        switch terminal.status {
        case .live:
            if let size = terminal.sessionSize, !reading, !terminal.readOnly {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button("\(size.cols)×\(size.rows) · Fit to Window") { terminal.fitToWindow() }
                            .controlSize(.small)
                            .help("Another client set this size. Click to take the window's size.")
                            .padding(8)
                    }
                }
            }
        case .attaching:
            ProgressView().controlSize(.small).padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        case .detached:
            EmptyView()
        case .failed(let message):
            Banner(text: message, button: "Reattach") { fleet.reattach(terminal) }
        case .ended(let code):
            Banner(text: "\(terminal.ref.name) ended\(code == 0 ? "" : " (exit \(code))")", button: nil) {}
        }
    }
}

/// ⌘V over a page, also for a picture.
private struct PasteKey: View {
    let visit: SessionVisit

    var body: some View {
        Button("Paste") { visit.pasteKey() }
            .keyboardShortcut("v")
            .opacity(0)
            .accessibilityHidden(true)
    }
}

/// Under a view-only window's session, where the input bar is otherwise.
struct ViewOnlyBar: View {
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Label("View only", systemImage: "eye")
                .font(.callout.weight(.semibold))
            Text("Nothing you type or click here reaches the session.")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            Button("Open to Type", action: open)
                .help("Open this session in a window that types into it")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.bar)
    }
}

/// A session in a window of its own that only watches (Open View Only,
/// plans/007): the terminal attaches read-only, and the page has no
/// answers. No sidebar and no window actions, so no menu acts on it.
struct ViewOnlyWindow: View {
    static let scene = "viewOnly"
    @State private var selection: SessionRef?
    @State private var voice = VoiceInput()

    init(ref: SessionRef?) {
        _selection = State(initialValue: ref)
    }

    var body: some View {
        Group {
            if selection != nil {
                TerminalScreen(selection: $selection, voice: voice, viewOnly: true, step: { _ in }) { EmptyView() }
                    .id(selection)
            } else {
                ContentUnavailableView("No session", systemImage: "eye")
            }
        }
        .frame(minWidth: 480, minHeight: 320)
        .navigationTitle(selection.map { "\(Nicknames.shared.session(machine: $0.machine, name: $0.name)) · View Only" } ?? "View Only")
        .navigationSubtitle(selection.map { Nicknames.shared.machine($0.machine) } ?? "")
    }
}

struct Banner: View {
    let text: String
    let button: String?
    let action: () -> Void

    var body: some View {
        VStack {
            HStack(spacing: 10) {
                Text(text).lineLimit(3)
                if let button { Button(button, action: action) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .padding(12)
            Spacer()
        }
    }
}

// MARK: - Menus

struct ETCommands: Commands {
    let fleet: Fleet
    @FocusedValue(\.windowActions) private var actions
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Sidebar.byMachineKey) private var byMachine = false

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Agent…") { actions?.start(false) }
                .keyboardShortcut("t")
                .disabled(actions == nil)
            // A shell, a command or another folder.
            Button("New Session…") { actions?.start(true) }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Send File…") {
                guard let urls = SendFilesWindow.pick() else { return }
                fleet.queueSend(urls)
                openWindow(id: "send")
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandMenu("Session") {
            Button("Next Session") { actions?.step(1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Session") { actions?.step(-1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            // As in the sidebar.
            Menu("Go To") {
                let rows = fleet.feed.listed(by: byMachine ? fleet.machines : nil).prefix(9)
                ForEach(Array(zip(1..., rows)), id: \.1.id) { n, row in
                    Button(row.displayTitle) { actions?.open(SessionRef(row)) }
                        .keyboardShortcut(KeyEquivalent(Character("\(n)")))
                }
            }
            .disabled(actions == nil)
            Divider()
            let visit = actions?.selection.flatMap { fleet.terminals[$0]?.visit }
            Button(visit?.isReading == true ? "Show Terminal" : "Show Page") { actions?.act(.page) }
                .keyboardShortcut("r")
                .disabled(visit?.transcript == nil || visit?.isManaged == true)
            Button("Open in New Window") { if let ref = actions?.selection { openWindow(value: ref) } }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(actions?.selection == nil)
            Button("Message…") { actions?.act(.message) }
                .disabled(actions?.selection.map { !fleet.feed.isOnBoard(machine: $0.machine, name: $0.name) } ?? true)
            Button("Rename…") { actions?.act(.rename) }
                .disabled(actions?.selection == nil)
            Button("Rename Machine…") { actions?.renameMachine() }
                .disabled(actions?.selection == nil)
            let managed = actions?.selection.map { Live.isManaged($0.name) } ?? false
            Button("Rename on Machine…") { actions?.act(.renameOnMachine) }
                .disabled(actions?.selection == nil || managed)
            Button("Fit to Window") {
                if let ref = actions?.selection { fleet.terminals[ref]?.fitToWindow() }
            }
            .disabled(actions?.selection == nil || managed)
            Divider()
            Button(managed ? "Close Managed Pi…" : "End Session…") { actions?.act(.end) }
                .disabled(actions?.selection == nil)
            Divider()
            Button("Refresh") {
                Task {
                    await fleet.refreshMachines()
                    await fleet.newsInSession()
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            Button("Reconnect") { fleet.connect() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandGroup(after: .toolbar) {
            Toggle("Sessions by Machine", isOn: $byMachine)
            Button("Bigger") { resizeFont(by: 1) }.keyboardShortcut("+")
            Button("Smaller") { resizeFont(by: -1) }.keyboardShortcut("-")
            Button("Actual Size") { setFont(13) }.keyboardShortcut("0")
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Debug Log") { openWindow(id: "log") }
        }
        // E.T.'s own Find, in the page or the terminal (plans/008), for the
        // system's Find, Spelling and Substitutions.
        CommandGroup(replacing: .textEditing) {
            Button("Find…") { actions?.find(.open) }
                .keyboardShortcut("f")
                .disabled(actions?.selection == nil)
            Button("Find Next") { actions?.find(.next) }
                .keyboardShortcut("g")
                .disabled(actions?.selection == nil)
            Button("Find Previous") { actions?.find(.previous) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(actions?.selection == nil)
        }
    }

    private func resizeFont(by delta: CGFloat) {
        setFont(min(max(SessionTerminal.fontSize + delta, 8), 32))
    }

    private func setFont(_ size: CGFloat) {
        SessionTerminal.fontSize = size
        for terminal in fleet.terminals.values { terminal.applyFontSize() }
    }
}

struct LogView: View {
    @Environment(Fleet.self) private var fleet

    var body: some View {
        ScrollView {
            Text(fleet.log.text)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .toolbar {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(AppInfo.buildLabel + "\n" + fleet.log.text, forType: .string)
            }
        }
    }
}
