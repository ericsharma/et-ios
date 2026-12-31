import ETCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let session = model.session {
                // A new view for another server's session: its state (the
                // Agents made in onAppear, the mic, sheets) is the old one's.
                SessionView(session: session)
                    .id(ObjectIdentifier(session))
            } else {
                NavigationStack { ServerListView() }
            }
        }
        .sheet(item: Binding(get: { model.pendingPairing }, set: { if $0 == nil { model.cancelPairing() } })) { pending in
            NavigationStack { PairingSheet(pending: pending) }
                .presentationDetents([.medium])
                .interactiveDismissDisabled(model.isPairing)
        }
        .alert("Pairing", isPresented: Binding(
            get: { model.pendingPairing == nil && model.pairingStatus != nil },
            set: { if !$0 { model.cancelPairing() } })) {
            Button("OK", role: .cancel) { model.cancelPairing() }
        } message: {
            Text(model.pairingStatus ?? "")
        }
    }
}

/// Confirms an `et://pair` link before E.T. sends its secret (PLAN-iroh §6.1).
struct PairingSheet: View {
    @Environment(AppModel.self) private var model
    let pending: PendingPairing

    var body: some View {
        Form {
            Section {
                LabeledContent("Machine", value: pending.ticket.hostName)
                LabeledContent("ID", value: String(pending.ticket.endpointId.prefix(8)))
                    .font(.body.monospaced())
            } footer: {
                Text("Check that the ID matches the start of the one `etd invite` printed. After pairing, this iPhone can open sessions and run commands on \(pending.ticket.hostName).")
            }
            if let status = model.pairingStatus {
                Section { Text(status).foregroundStyle(model.isPairing ? Color.secondary : Color.red) }
            }
        }
        .navigationTitle("Pair with \(pending.ticket.hostName)?")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { model.cancelPairing() }.disabled(model.isPairing)
            }
            ToolbarItem(placement: .confirmationAction) {
                if model.isPairing { ProgressView() } else { Button("Pair") { model.confirmPairing() } }
            }
        }
    }
}

// MARK: - Servers

struct ServerListView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: ServerConfig?
    @State private var scanning = false

    var body: some View {
        Group {
            if model.servers.isEmpty {
                // No servers yet: the scanner is the start screen.
                VStack(spacing: 0) {
                    PairScannerView()
                    Button("Paste pairing link") { pastePairingLink() }
                        .padding()
                }
            } else {
                serverList
            }
        }
        .navigationTitle("E.T.")
        .toolbar {
            Menu {
                Button("Scan QR code", systemImage: "qrcode.viewfinder") { scanning = true }
                Button("Paste pairing link", systemImage: "link") { pastePairingLink() }
            } label: { Image(systemName: "plus") }
        }
        .sheet(item: $editing) { server in
            NavigationStack { ServerEditView(server: server) }
        }
        // Pushed, not presented: RootView presents the confirm sheet.
        .navigationDestination(isPresented: $scanning) {
            PairScannerView().navigationTitle("Scan QR code").navigationBarTitleDisplayMode(.inline)
        }
        // Back to the list once a link is read.
        .onChange(of: model.pendingPairing?.id) { _, id in if id != nil { scanning = false } }
    }

    private var serverList: some View {
        List {
            if let file = model.incomingFile {
                Section {
                    Label("Connect to a server to send \(file.name) to a window.", systemImage: "doc")
                    Button("Discard", role: .destructive) { model.incomingFile = nil }
                }
            }
            Section("Servers") {
                ForEach(model.servers) { server in
                    Button { model.connect(server) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.displayName).font(.headline)
                            Text(server.addressLabel)
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    .contextMenu {
                        Button("Edit") { editing = server }
                        Button("Delete", role: .destructive) { model.delete(server) }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { model.delete(server) }
                        Button("Edit") { editing = server }
                    }
                }
            }
            SettingsLinks(session: nil, footer: AppInfo.buildLabel)
        }
    }
}

extension ServerListView {
    func pastePairingLink() {
        model.receivePairingLink(UIPasteboard.general.string ?? "")
    }
}

/// A server comes from pairing; only its name can change.
struct ServerEditView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let server: ServerConfig
    @State private var name = ""

    var body: some View {
        Form {
            Section("Server") {
                TextField("Name", text: $name)
                LabeledContent("Machine", value: server.host)
                LabeledContent("etd ID", value: String((server.irohEndpointId ?? "").prefix(8))).font(.body.monospaced())
            }
        }
        .navigationTitle("Edit server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    var updated = server
                    updated.name = name.trimmingCharacters(in: .whitespaces)
                    model.save(updated)
                    dismiss()
                }
            }
        }
        .onAppear { name = server.name }
    }
}

struct DebugLogView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            List(Array(model.log.lines.enumerated()), id: \.offset) { item in
                Text(item.element).font(.caption2.monospaced()).id(item.offset)
            }
            .listStyle(.plain)
            .onAppear { proxy.scrollTo(model.log.lines.count - 1, anchor: .bottom) }
        }
        .navigationTitle("Debug log")
        .toolbar { ShareLink(item: model.log.text) }
    }
}

// MARK: - Session

struct SessionView: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: SessionController
    @State private var showLog = false
    @State private var showSettings = false
    /// Made on first use (PLAN-agents); the Board and the strip over a
    /// terminal show it.
    @State private var agents: Agents?
    @State private var showFiles = false
    /// A pushed file that Files fetches and shows.
    @State private var openingFile: ReceivedRequest?
    @State private var showBrowser = false
    /// The Board or the Logbook, full screen (an iPad needs the width for 3
    /// columns). One at a time: a link from one to the other replaces it.
    @State private var cover: Cover?
    /// The task or Confirm the Board shows when it opens (plans/003).
    @State private var boardRoute: AppRoute?
    /// The ranked list over a session (a tap on its title).
    @State private var showSwitcher = false
    /// A long press on the title.
    @State private var actions = SessionActions()
    @AppStorage(HomeView.byMachineKey) private var byMachine = false
    /// Brief message under the header (e.g. no "Next:" to read).
    @State private var notice: String?
    @State private var showReadAloud = false
    /// The speaker's work: a summary of the last reply ("hold the
    /// speaker"), or the voice of a "Next:" line.
    @State private var speakerRun = CurrentRun()
    @State private var voice = VoiceInput()
    /// Find (⌘F, ⋯ → Find; plans/008) in what the session shows.
    @State private var find = FindCommand()
    /// The pinned session's part of the width (plans/008).
    @State private var pinnedShare: CGFloat = 0.5
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Remembered. The split view needs it from the start: set when it
    /// appears, it does not hide the sidebar.
    @State private var sidebar: NavigationSplitViewVisibility = UserDefaults.standard.bool(forKey: "sidebarHidden") ? .detailOnly : .all
    /// A wide window has Home in its sidebar, beside the session
    /// (docs/PLAN-focus.md D7).
    private var homeAside: Bool { sizeClass == .regular && sidebar != .detailOnly }

    var body: some View {
        Group {
            if sizeClass == .regular {
                // iPad, full width (SPEC §5.9), and a large iPhone on its side.
                NavigationSplitView(columnVisibility: $sidebar) {
                    home
                        .scrollContentBackground(.hidden)
                        .contentMargins(.top, 8, for: .scrollContent)
                        .navigationTitle(session.machines.isEmpty ? session.server.displayName : session.feed.headline)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItemGroup(placement: .topBarTrailing) { homeButtons } }
                        .navigationSplitViewColumnWidth(ideal: 340)
                } detail: {
                    GeometryReader { geometry in
                        HStack(spacing: 0) {
                            VStack(spacing: 0) {
                                header
                                content
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            // Pin beside (plans/008): a second session.
                            if let pinned = session.pinnedWindow, session.currentWindow != nil {
                                SplitDivider(share: $pinnedShare, width: geometry.size.width)
                                PinnedPane(session: session, page: pinned)
                                    .frame(width: geometry.size.width * pinnedShare)
                            }
                        }
                    }
                    .toolbar(.hidden, for: .navigationBar)
                    .background(Color(Theme.background))
                }
                .navigationSplitViewStyle(.balanced)
                .onChange(of: sidebar) { _, value in UserDefaults.standard.set(value == .detailOnly, forKey: "sidebarHidden") }
            } else {
                VStack(spacing: 0) {
                    header
                    content
                }
            }
        }
        .background(Color(Theme.background))
        .background { ShortcutKeys(session: session, find: find, toggleSidebar: toggleSidebar) }
        // Two sessions side by side need an iPad's full width.
        .onChange(of: sizeClass, initial: true) { _, size in
            session.canPin = size == .regular && UIDevice.current.userInterfaceIdiom == .pad
        }
        // Another session, or another view of it: its own Find.
        .onChange(of: findPlace) { find.close() }
        .sheet(isPresented: $session.showNewWindow) {
            StartSheet(desk: session, agents: agents, prompt: session.firstPrompt, machine: session.mmMachineName) {
                session.openMm(machine: $0, name: $1)
            }
        }
        .sheet(item: $session.watchRequest) { WatchSheet(request: $0, desk: session) }
        .sheet(item: $session.composeRequest) { request in
            ComposeSheet(session: session, page: request.page, text: request.text,
                         dictated: request.dictated ? request.text : nil, fromDraft: request.fromDraft)
        }
        .lostMessageAlert(session.reader)
        .sheet(item: Binding(get: { session.state == .connected ? model.incomingFile : nil },
                             set: { if $0 == nil { model.incomingFile = nil } })) { file in
            SendFileSheet(session: session, file: file) { model.incomingFile = nil }
        }
        .sheet(isPresented: $showReadAloud) {
            NavigationStack {
                ReadAloudSettingsView(session: session).toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showReadAloud = false } }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsScreen(session: session) { showSettings = false }
        }
        .sheet(isPresented: $showSwitcher) {
            AgentSwitcher(session: session) { show($0) }
        }
        .sessionActions($actions, session: session)
        .alert("Restore", isPresented: Binding(get: { session.mmRestoreOutput != nil }, set: { if !$0 { session.mmRestoreOutput = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.mmRestoreOutput ?? "")
        }
        .sheet(isPresented: $showFiles, onDismiss: { openingFile = nil }) {
            NavigationStack {
                FilesView(session: session, opening: openingFile).toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showFiles = false } }
                }
            }
        }
        // Full screen: an iPad needs the width for 3 columns.
        .fullScreenCover(isPresented: $showBrowser) {
            BrowserScreen(session: session) { showBrowser = false }
        }
        .modifier(LocalLinks(session: session, showBrowser: $showBrowser))

        .fullScreenCover(item: $cover) { cover in
            switch cover {
            case .board: BoardScreen(session: session, agents: agents, opening: $boardRoute) { self.cover = nil }
            case .logbook: LogbookScreen(session: session, agents: agents) { self.cover = nil }
            }
        }
        .onChange(of: session.requested, initial: true) { _, route in
            guard let route else { return }
            session.requested = nil
            show(route)
        }
        .onAppear {
            if agents == nil {
                agents = Agents(hosts: { [session] in session.directHosts() }, log: { [session] in session.log.add($0) })
            }
        }
        // Home or a closed page: the bubble and the mic button go with the
        // page, so the mic stops too. Its words go to the page they were
        // said for, as after a tap on stop.
        .onChange(of: session.currentWindow == nil) { _, home in
            if home { Task { await voice.finish() } }
        }
        .onDisappear { Task { await voice.finish() } }
        .sheet(isPresented: $showLog) {
            NavigationStack {
                DebugLogView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { showLog = false } }
                }
            }
        }
    }

    private var home: some View { HomeView(session: session) { show($0) } }

    /// What Find looks in: changes when the view on top does.
    private var findPlace: [AnyHashable] {
        [session.currentWindowID, session.currentWindow.map { session.isReading($0) }, session.copilotMode, session.selectMode?.id]
    }

    private enum Cover: Identifiable {
        case board, logbook
        var id: Self { self }
    }

    /// A place a push, the widget or another screen names (plans/003).
    private func show(_ route: AppRoute) {
        showSwitcher = false
        switch route {
        case .board, .boardTask, .boardChanges, .boardConfirm:
            boardRoute = route
            cover = .board
        case .logbook(let machine, let name):
            session.logbook.open(machine: machine, mmSession: name)
            cover = .logbook
        case .session:
            // AppModel opens it once its machine is there.
            cover = nil
        case .home:
            cover = nil
            session.showHome()
        case .file(let machine, let file):
            cover = nil
            openingFile = ReceivedRequest(machine: session.mmMachineName(for: machine), file: file)
            showFiles = true
        case .pair:
            break
        }
    }

    /// By machine, and +: with Home's list.
    @ViewBuilder private var homeButtons: some View {
        Button { withAnimation { byMachine.toggle() } } label: {
            Image(systemName: "server.rack").foregroundStyle(byMachine ? Theme.accent : .secondary)
        }
        .accessibilityLabel(byMachine ? "Show by need" : "Show by machine")
        Button { session.showNewWindow = true } label: { Image(systemName: "plus") }
            .disabled(session.state != .connected || session.machines.isEmpty)
            .accessibilityLabel("New session")
    }

    /// Under a session's header, unless its question is in the sidebar.
    private var hasNextBar: Bool { session.currentWindow != nil && (!homeAside || byMachine) }

    /// One row: back and the session's title (or Home's heading) on the
    /// left; speaker and ⋯ on the right (PLAN-ui-cleanup U1, PLAN-focus §3.3).
    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                // The sidebar itself has the button that hides it.
                if sizeClass == .regular, !homeAside {
                    Button(action: toggleSidebar) { Image(systemName: "sidebar.left").font(.title3) }
                        .accessibilityLabel("Show sidebar")
                }
                // Connected needs no sign; the banner over the terminal
                // says what else is going on.
                if session.state != .connected {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                }
                mmTitle
                Spacer(minLength: 4)
                if let page = session.currentWindow {
                    if page.transcript != nil, !page.isManaged { readButton(page) }
                    speakerButton
                }
                // In a session: ⋯ → New session….
                if session.currentWindow == nil, !homeAside { homeButtons.font(.title3) }
                moreMenu
            }
            .padding(.horizontal, 12)
            if hasNextBar, session.state == .connected, let next = session.nextAsking {
                NextBar(row: next.row) { session.currentWindowID = next.page.id }
                    // Answered at its machine or on another device: it goes
                    // away.
                    .task {
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(10))
                            guard !Task.isCancelled else { return }
                            await session.newsInSession()
                        }
                    }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, hasNextBar && session.nextAsking != nil ? 0 : 6)
        .background(Theme.surface)
        .animation(.snappy, value: session.nextAsking?.row.id)
    }

    /// ⋯: new, the places to go, settings, then the build and the
    /// connection's path (PLAN-ui-cleanup U2). The same on iPhone and iPad.
    private var moreMenu: some View {
        Menu {
            let ready = session.state == .connected
            Section {
                Button("New session…", systemImage: "plus") { session.showNewWindow = true }.disabled(!ready)
                if session.currentWindow != nil {
                    Button("Find…", systemImage: "magnifyingglass") { find.ask(.open) }
                }
                pinMenu
            }
            Section {
                Button(boardTitle, systemImage: "checklist") { show(.board) }.disabled(!ready)
                Button("Logbook", systemImage: "book.pages") { cover = .logbook }.disabled(!ready)
                Button("Files", systemImage: "folder") { showFiles = true }.disabled(!ready)
                Button("Browser", systemImage: "globe") { showBrowser = true }.disabled(!ready)
            }
            Section {
                if session.isDisconnected {
                    Button("Reconnect", systemImage: "arrow.clockwise") { session.reconnect() }
                }
                Button("Settings", systemImage: "gearshape") { showSettings = true }
            }
            Section { Text(AppInfo.buildLabel + (session.pathLabel.map { " · \($0)" } ?? "")) }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
                .overlay(alignment: .topTrailing) {
                    // Board tasks for you (PLAN-board §3.8).
                    if session.feed.forYou > 0 {
                        Text("\(session.feed.forYou)")
                            .font(.caption2.weight(.bold)).monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4).frame(minWidth: 15, minHeight: 15)
                            .background(.red, in: Capsule())
                            .offset(x: 7, y: -7)
                            .accessibilityLabel("\(session.feed.forYou) Board tasks for you")
                    }
                }
        }
        .accessibilityLabel("More")
    }

    /// iPad: another open session beside this one, or the pinned one's
    /// Swap and Unpin (plans/008).
    @ViewBuilder private var pinMenu: some View {
        if let pinned = session.pinnedWindow {
            Button("Swap sides", systemImage: "arrow.left.arrow.right") { session.swapPinned() }
            Button("Unpin \(session.title(for: pinned))", systemImage: "rectangle") { session.unpin() }
        } else if session.canPin, let current = session.currentWindow {
            let others = session.windows.filter { $0 !== current && !$0.isManaged && $0.mm != nil }
            if !others.isEmpty {
                Menu("Pin beside", systemImage: "rectangle.split.2x1") {
                    ForEach(others) { page in
                        Button(session.title(for: page)) {
                            if let link = page.mm { session.pinBeside(machine: link.machine, name: link.name) }
                        }
                    }
                }
            }
        }
    }

    private var boardTitle: String {
        session.feed.forYou > 0 ? "Board · \(session.feed.forYou) for you" : "Board"
    }

    /// Back to Home, then the session's title with the project and machine
    /// under it (tap: the ranked list, to go to any other; long press: what
    /// can be done with this one). On Home: what is up.
    @ViewBuilder private var mmTitle: some View {
        if let page = session.currentWindow {
            Button { session.showHome() } label: {
                Image(systemName: "chevron.left").font(.title3.weight(.semibold))
                    .frame(width: 28, height: 36).contentShape(Rectangle())
            }
            .accessibilityLabel("Home")
            Button { showSwitcher = true } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        if let agent = session.preset(for: page).profile {
                            AgentMark(profile: agent, size: 15)
                        }
                        Text(session.title(for: page)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Text(session.place(of: page) + (page.readOnly ? " · view only" : "")).foregroundStyle(.secondary)
                        hello.layoutPriority(1)
                    }
                    .font(.caption).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                if let link = page.mm { actions.menu($actions, session: session, machine: link.machine, name: link.name) }
            }
            .accessibilityLabel("\(session.title(for: page)), \(session.place(of: page)). Go to another session")
            // What its folder changed so far (Board #448), asked once a minute.
            .task(id: page.mm.map { $0.machine + "/" + $0.name }) {
                guard let link = page.mm, !page.isManaged else { return }
                while !Task.isCancelled {
                    await session.feed.refreshChanges(machine: link.machine, name: link.name, host: try? session.direct(link.machine))
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            if let link = page.mm, !page.isManaged, let count = session.feed.changesCount(machine: link.machine, name: link.name) {
                Button { actions.changes = SessionActions.Target(machine: link.machine, name: link.name) } label: {
                    Label("\(count)", systemImage: "plus.forwardslash.minus").font(.caption.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 8).frame(minHeight: 28)
                        .background(Theme.accent.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Changes: \(count) file\(count == 1 ? "" : "s")")
            }
        } else if homeAside {
            // The sidebar has the heading.
            hello.font(.title3)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                hello.font(.caption)
                Text(session.machines.isEmpty ? session.server.displayName : session.feed.headline)
                    .font(.title2.weight(.bold)).lineLimit(1)
            }
        }
    }

    private var hello: some View {
        Text(AppInfo.greeting).fontWeight(.semibold).foregroundStyle(Theme.accent).lineLimit(1)
    }

    /// The agent's conversation as a page, or its terminal.
    private func readButton(_ page: WindowPage) -> some View {
        let reading = session.isReading(page)
        return Button { withAnimation(.snappy) { session.setReading(!reading, page) } } label: {
            Image(systemName: reading ? "terminal" : "doc.plaintext").font(.title3)
                .frame(width: 28, height: 36).contentShape(Rectangle())
        }
        .accessibilityLabel(reading ? "Show the terminal" : "Show as a page")
    }

    /// Tap: read the last "Next:" line. Hold: summarize the agent's whole
    /// last reply on the summary model, then read that. Tap again to stop
    /// or cancel.
    private var speakerButton: some View {
        let busy = speakerRun.isRunning
        return Group {
            if busy {
                ProgressView().frame(width: 24, height: 24)
            } else {
                Image(systemName: Speaker.shared.isSpeaking ? "stop.circle" : "speaker.wave.2").font(.title3)
            }
        }
        .foregroundStyle(session.currentWindow == nil ? Color.secondary : Theme.accent)
        .contentShape(Rectangle())
        .onTapGesture { speakerTapped() }
        .onLongPressGesture(minimumDuration: 0.4) { summarizeReply() }
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(busy ? "Cancel summary" : Speaker.shared.isSpeaking ? "Stop reading" : "Read the Next: line")
        .accessibilityAction { speakerTapped() }
        .accessibilityAction(named: "Summarize last reply") { summarizeReply() }
    }

    private func speakerTapped() {
        if speakerRun.isRunning {
            speakerRun.cancel()
            return
        }
        speakNext()
    }

    private func summarizeReply() {
        guard !speakerRun.isRunning, let page = session.currentWindow else { return }
        Speaker.shared.stop()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        speakerRun.start {
            do {
                let summary = try await session.summarizeLastReply(in: page)
                guard !Task.isCancelled else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await session.say(summary)
            } catch is CancellationError {
            } catch SummaryError.notConfigured {
                // First hold: go straight to the setup screen.
                showReadAloud = true
            } catch {
                guard !Task.isCancelled else { return }
                showNotice(error.localizedDescription)
            }
        }
    }

    private func showNotice(_ text: String) {
        notice = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if notice == text { notice = nil }
        }
    }

    /// Reads the current window's last "Next:" line aloud; tap again to stop.
    private func speakNext() {
        if Speaker.shared.isSpeaking {
            Speaker.shared.stop()
            return
        }
        guard !speakerRun.isRunning, let page = session.currentWindow else { return }
        // Under speakerRun so the button spins while the voice is fetched
        // (about a second) and a tap cancels it; no "Summarizing" toast.
        speakerRun.start(timed: false) {
            if let next = await session.nextStep(in: page) {
                await session.say(next)
            } else {
                showNotice("No \u{201C}Next:\u{201D} line in \(page.name) · hold for a summary")
            }
        }
    }

    private func toggleSidebar() {
        withAnimation { sidebar = sidebar == .detailOnly ? .all : .detailOnly }
    }

    @ViewBuilder private var content: some View {
        if session.currentWindow == nil, !session.machines.isEmpty {
            Group {
                if homeAside {
                    ContentUnavailableView("No session is open", systemImage: "rectangle.lefthalf.inset.filled",
                                           description: Text("Tap one on the left, or start one with +."))
                } else {
                    home
                }
            }
            .overlay(alignment: .top) { topToast }
        } else {
            VStack(spacing: 0) {
                if session.state == .connected, let agents, let mm = session.currentWindow?.mm {
                    SessionAgentStrip(agents: agents, machine: mm.machine, name: mm.name)
                }
                stateContent
            }
        }
    }

    /// The terminal area is one branch for all states: a page keeps its place
    /// while the connection comes back.
    @ViewBuilder private var stateContent: some View {
        switch session.state {
        case .connecting(let message) where session.windows.isEmpty:
            centered { ProgressView(); Text(message).foregroundStyle(.secondary) }
        case .failed(let message) where session.windows.isEmpty:
            centered {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(Theme.active)
                Text(message).multilineTextAlignment(.center)
                Button("Retry") { session.reconnect() }.buttonStyle(.borderedProminent)
                Button("Debug log") { showLog = true }
            }
        default:
            terminalArea
        }
    }

    /// Pages, key row and compose bar. While not connected, the last screen
    /// stays visible, dimmed, with a status banner (SPEC §5.7).
    private var terminalArea: some View {
        let reading = session.currentWindow.map { session.isReading($0) } ?? false
        return VStack(spacing: 6) {
            Group {
                if session.copilotMode, let page = session.currentWindow, session.state == .connected {
                    CopilotView(desk: session, page: page, close: { session.copilotMode = false },
                                swipe: { session.switchWindow(next: $0) }, readAloud: { await session.say($0) })
                        .environment(\.findCommand, session.selectMode == nil ? find : nil)
                        .transition(.opacity)
                } else {
                    // The terminals stay under the page: attached, and at
                    // the right size.
                    WindowPager(session: session)
                        .overlay(alignment: .top) {
                            // Over the terminal, so it keeps its size.
                            if find.isOpen, !reading, session.selectMode == nil, let page = session.currentWindow, !page.isManaged {
                                TerminalFind(command: find, view: page.terminal.view).id(page.id)
                            }
                        }
                        .overlay {
                            if reading, let page = session.currentWindow, let key = page.transcript {
                                ReadView(host: SessionPage(desk: session, page: page), key: key).id(key)
                                    .environment(\.findCommand, session.selectMode == nil ? find : nil)
                                    .transition(.opacity)
                            } else if let page = session.currentWindow, page.isManaged, let link = page.mm {
                                let newest = session.logbook.newest(machine: link.machine, mmSession: link.name)
                                ManagedNoPage(row: session.row(for: page), openLogbook: newest.map { found in
                                    { session.openTranscript(found.key, of: link.name) }
                                })
                            }
                        }
                }
            }
                // What is on a page can be read without a connection.
                .overlay { if session.state != .connected, !reading { Color.black.opacity(0.3) } }
                .allowsHitTesting(session.state == .connected || reading)
                .animation(.snappy, value: session.copilotMode)
            if let page = session.currentWindow, session.state == .connected, !page.isManaged {
                if page.readOnly {
                    HStack {
                        Label("View only", systemImage: "eye").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open to type") {
                            if let link = page.mm { session.openMm(machine: link.machine, name: link.name) }
                        }
                    }
                    .padding(.horizontal, 16).frame(height: 40)
                    .padding(.bottom, 6)
                } else {
                    KeyRow(session: session, page: page, voice: voice)
                        .padding(.bottom, 6)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let page = session.currentWindow, voice.state != .idle {
                ListeningBubble(session: session, page: page, voice: voice)
                    .padding(.bottom, 84)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let page = session.currentWindow, page.dictationPrompt {
                DictationEditButton(page: page)
                    .padding(.bottom, 84)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: session.currentWindow?.dictationPrompt)
        .overlay {
            if let request = session.selectMode {
                SelectModeView(session: session, request: request)
                    .environment(\.findCommand, find)
                    .transition(.opacity)
            }
        }
        .animation(.snappy, value: voice.state)
        .overlay(alignment: .top) { topToast }
        .task(id: session.visit) { await session.followVisit() }
        // With a keyboard, a terminal is ready to type in too; not one whose
        // page is on its way: that does not come while the owner types.
        .task(id: [session.currentWindowID, reading, session.state == .connected, HardwareKeyboard.shared.isAtHand] as [AnyHashable]) {
            guard HardwareKeyboard.shared.isAtHand, !reading, session.selectMode == nil, session.state == .connected,
                  let page = session.currentWindow, !session.awaitsPage(page) else { return }
            _ = page.terminal.view.becomeFirstResponder()
        }
        // Without a connection, what is typed into a terminal goes nowhere.
        .onChange(of: session.state == .connected) { _, connected in
            if !connected { _ = session.currentWindow?.terminal.view.resignFirstResponder() }
        }
        .alert("Dictation", isPresented: Binding(get: { voice.error != nil }, set: { if !$0 { voice.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(voice.error ?? "")
        }
    }

    /// One toast over the top, the most important one (PLAN-ui-cleanup
    /// U4): the connection, a bell, a running summary, an upload, a notice.
    private var topToast: some View {
        Group {
            if session.state != .connected {
                statusBanner
            } else if let page = session.bellBanner {
                Button { session.openBell(page) } label: {
                    Label(bellText(page), systemImage: "bell.fill")
                        .foregroundStyle(Color(Theme.background))
                        .toast(tint: Theme.accent)
                }
                .buttonStyle(.plain)
            } else if let started = speakerRun.started {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Label("Summarizing \(session.currentWindow.map { session.agentName(for: $0) } ?? "the agent")'s reply… \(Int(context.date.timeIntervalSince(started))) s · tap 🔊 to cancel",
                          systemImage: "text.badge.checkmark")
                        .monospacedDigit()
                        .toast()
                }
            } else if let send = session.sends.first {
                SendToast(send: send, more: session.sends.count - 1) { session.cancelSend(send) }
            } else if let status = session.uploadStatus {
                Label(status, systemImage: "paperclip").toast()
            } else if let notice {
                Label(notice, systemImage: "speaker.slash").toast()
            } else if let notice = session.mmNotice {
                Label(notice, systemImage: "info.circle").toast()
            }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
        .animation(.snappy, value: toastKey)
    }

    private func bellText(_ page: WindowPage) -> String {
        let title = session.title(for: page)
        if page.id == session.currentWindowID { return "\(title) is done" }
        return "\(title) \(session.row(for: page)?.group == .asks ? "asks you" : "is done"): tap" + (session.currentWindow == nil ? " to open" : ", or swipe left")
    }

    /// Changes whenever the toast does, for its animation.
    private var toastKey: String {
        [session.state == .connected ? "" : "state", session.bellBanner?.name ?? "", speakerRun.started == nil ? "" : "summary",
         session.sends.first.map { "send \(ObjectIdentifier($0).hashValue)" } ?? "",
         session.uploadStatus ?? "", notice ?? "", session.mmNotice ?? ""].joined(separator: "|")
    }

    @ViewBuilder private var statusBanner: some View {
        switch session.state {
        case .connected:
            EmptyView()
        case .failed(let message):
            banner(color: .red) {
                Text(message).font(.footnote)
                Button("Retry") { session.reconnect() }.buttonStyle(.borderedProminent).controlSize(.small)
            }
        case .disconnected where !session.isReconnecting:
            banner(color: .gray) {
                Text("Disconnected").font(.footnote)
                Button("Reconnect") { session.reconnect() }.buttonStyle(.borderedProminent).controlSize(.small)
            }
        default:
            banner(color: .orange) { ProgressView().controlSize(.small); Text("Reconnecting…").font(.footnote) }
        }
    }

    private func banner<C: View>(color: Color, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10, content: content)
            .toast(tint: color)
    }

    private func centered<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 16, content: content)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusColor: Color {
        switch session.state {
        case .connected: .green
        case .failed: .red
        case .disconnected: .gray
        default: .orange
        }
    }
}

/// Shows the current window. All terminals stay alive and laid out (so
/// they keep receiving output and the right size); only one is visible.
/// Switch windows with a two-finger swipe.
struct WindowPager: View {
    @Bindable var session: SessionController

    var body: some View {
        ZStack {
            // The pinned one is in its own pane (`PinnedPane`): a terminal
            // view has one place.
            ForEach(session.windows.filter { $0.id != session.pinnedWindowID }) { page in
                let current = page.id == session.currentWindowID
                TerminalPane(host: page.terminal)
                    // A managed page has no terminal under it (plans/012).
                    .opacity(page.isManaged ? 0 : 1)
                    .opacity(current ? 1 : 0)
                    .allowsHitTesting(current && !page.isManaged)
                    .accessibilityHidden(!current || page.isManaged)
            }
        }
        .onChange(of: session.currentWindowID) {
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }
}

/// The line between the session and the one pinned beside it: drag it to
/// give either more of the width (a third to two thirds).
struct SplitDivider: View {
    @Binding var share: CGFloat
    let width: CGFloat
    @State private var start: CGFloat?

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(start == nil ? 0.12 : 0.3))
            .frame(width: 1)
            .overlay {
                Capsule().fill(Color.white.opacity(0.35)).frame(width: 4, height: 36)
            }
            .frame(width: 16)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? share
                    start = from
                    share = min(max(from - drag.translation.width / max(width, 1), 1.0 / 3), 2.0 / 3)
                }
                .onEnded { _ in start = nil })
            .accessibilityElement()
            .accessibilityLabel("Width of the pinned session")
            .accessibilityValue("\(Int(share * 100)) percent")
            .accessibilityAdjustableAction { direction in
                share = min(max(share + (direction == .increment ? 0.1 : -0.1), 1.0 / 3), 2.0 / 3)
            }
    }
}

/// The session pinned beside the current one (iPad, plans/008): its name,
/// Swap and Unpin, then its page or its terminal. A keyboard types into it
/// once it is tapped; the key row stays with the session on the left.
struct PinnedPane: View {
    let session: SessionController
    let page: WindowPage

    var body: some View {
        let reading = session.isReading(page)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let agent = session.preset(for: page).profile { AgentMark(profile: agent, size: 15) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title(for: page)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(session.place(of: page)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if page.transcript != nil {
                    Button { withAnimation(.snappy) { session.setReading(!reading, page) } } label: {
                        Image(systemName: reading ? "terminal" : "doc.plaintext")
                    }
                    .accessibilityLabel(reading ? "Show the terminal" : "Show as a page")
                }
                Button { session.swapPinned() } label: { Image(systemName: "arrow.left.arrow.right") }
                    .accessibilityLabel("Swap sides")
                Button { session.unpin() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("Unpin")
            }
            .font(.title3)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.surface)
            ZStack {
                TerminalPane(host: page.terminal)
                    .opacity(reading ? 0 : 1)
                    .allowsHitTesting(!reading)
                if reading, let key = page.transcript {
                    ReadView(host: SessionPage(desk: session, page: page), key: key).id(key)
                        .transition(.opacity)
                }
            }
            .background(Color(Theme.background))
            .overlay { if session.state != .connected, !reading { Color.black.opacity(0.3) } }
        }
    }
}

/// Hardware-keyboard shortcuts (SPEC §5.9). Invisible buttons, so the
/// shortcuts work and show in the ⌘-hold overlay; everything else goes to
/// the terminal, or to the page's message field.
struct ShortcutKeys: View {
    let session: SessionController
    let find: FindCommand
    let toggleSidebar: () -> Void

    var body: some View {
        Group {
            Button("Previous session") { session.switchWindow(next: false) }.keyboardShortcut("[", modifiers: .command)
            Button("Next session") { session.switchWindow(next: true) }.keyboardShortcut("]", modifiers: .command)
            ForEach(1..<10) { n in
                Button("Session \(n) of the list") { session.openListed(n - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command)
            }
            Button("New session") { session.showNewWindow = true }.keyboardShortcut("t", modifiers: .command)
            Button("Compose") {
                if let page = session.currentWindow { session.composeRequest = .draft(of: page, in: session) }
            }.keyboardShortcut("k", modifiers: .command)
            Button("Page or terminal") {
                if let page = session.currentWindow, page.transcript != nil { session.setReading(!session.isReading(page), page) }
            }.keyboardShortcut("r", modifiers: .command)
            Button("Toggle sidebar", action: toggleSidebar).keyboardShortcut("\\", modifiers: .command)
            // In the page, the terminal, Copilot or select mode (plans/008).
            Button("Find") { if session.currentWindow != nil { find.ask(.open) } }.keyboardShortcut("f", modifiers: .command)
            Button("Find next") { if find.isOpen { find.ask(.next) } }.keyboardShortcut("g", modifiers: .command)
            Button("Find previous") { if find.isOpen { find.ask(.previous) } }.keyboardShortcut("g", modifiers: [.command, .shift])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// "Open in E.T.": pick the agent or session a file goes to. E.T. sends it
/// to ~/etd-downloads on its machine and types the path there (no Enter).
struct SendFileSheet: View {
    let session: SessionController
    let file: IncomingFile
    let done: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Text("The file goes to the agent's machine, and its path is typed at the prompt, ready to send.")
                    .font(.caption).foregroundStyle(.secondary)
                SessionPickerRows(machines: session.machines) { machine, name in
                    session.openMm(machine: machine, name: name)
                    if let page = session.currentWindow { session.sendFiles([file.url], to: page, staged: true) }
                    done()
                }
            }
            .environment(\.rankedSessions, session.feed.picks)
            .navigationTitle(file.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: done) }
            }
        }
    }
}

extension View {
    /// Every toast over the terminal looks like this (PLAN-ui-cleanup U4):
    /// material for news, a tint when it wants a tap.
    func toast(tint: Color? = nil, shape: some Shape = Capsule()) -> some View {
        font(.subheadline.weight(.semibold))
            .lineLimit(2)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background {
                if let tint {
                    shape.fill(tint.opacity(0.9))
                } else {
                    shape.fill(.ultraThinMaterial)
                }
            }
            .padding(.top, 8).padding(.horizontal, 16)
    }
}

/// A send in progress (plans/006): what, where, a bar with bytes, Cancel.
struct SendToast: View {
    let send: PhoneSend
    /// Other sends that wait behind this one.
    let more: Int
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Sending \(send.label) to \(send.machine)" + (more > 0 ? " (+\(more))" : ""))
                    .lineLimit(1).truncationMode(.middle)
                if let fraction = send.fraction {
                    ProgressView(value: fraction)
                    Text("\(bytes(send.done)) of \(bytes(send.total))" + (send.path.map { " · \($0)" } ?? ""))
                        .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
            Button("Cancel", action: cancel)
                .buttonStyle(.bordered).controlSize(.small)
        }
        .frame(maxWidth: 420)
        .toast(shape: RoundedRectangle(cornerRadius: 16))
    }

    private func bytes(_ count: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: count), countStyle: .file)
    }
}

/// An agent's link to its machine's localhost, in a page or a terminal
/// (Board #452): asked once, then the Browser. Its own modifier: the
/// session view's chain is long for the type checker as it is.
private struct LocalLinks: ViewModifier {
    @Bindable var session: SessionController
    @Binding var showBrowser: Bool

    func body(content: Content) -> some View {
        content
            .confirmationDialog(question, isPresented: asking, titleVisibility: .visible, presenting: session.localAsk) { ask in
                Button("Open") { open(ask) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(LocalLink.detail)
            }
            .alert("The link did not open", isPresented: failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(session.localFailure ?? "")
            }
            .environment(\.openURL, OpenURLAction(handler: handle))
    }

    private var question: String {
        guard let ask = session.localAsk else { return "" }
        return LocalLink.question(port: ask.port, machine: ask.machine, device: UIDevice.current.model)
    }

    private var asking: Binding<Bool> {
        Binding(get: { session.localAsk != nil }, set: { if !$0 { session.localAsk = nil } })
    }

    private var failed: Binding<Bool> {
        Binding(get: { session.localFailure != nil }, set: { if !$0 { session.localFailure = nil } })
    }

    private func open(_ ask: LocalAsk) {
        Task { if await session.openLocal(ask) { showBrowser = true } }
    }

    /// A page's link: one to the machine itself asks; any other as ever.
    private func handle(_ url: URL) -> OpenURLAction.Result {
        guard LocalLink.port(url) != nil, session.currentWindow?.mm != nil else { return .systemAction }
        session.openLink(url)
        return .handled
    }
}
