import ETCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let session = model.session {
                SessionView(session: session)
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
                Text("Check that the ID matches the start of the one `etd pair` printed. After pairing, this iPhone can open sessions and run commands on \(pending.ticket.hostName).")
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
    @State private var showLogbook = false
    /// Made on first use (PLAN-agents); the Board and the strip over a
    /// terminal show it.
    @State private var agents: Agents?
    @State private var showFiles = false
    @State private var showBrowser = false
    @State private var showBoard = false
    /// The ranked list over a session (a tap on its title).
    @State private var showSwitcher = false
    /// A long press on the title.
    @State private var actions = SessionActions()
    @AppStorage(HomeView.byMachineKey) private var byMachine = false
    /// Brief message under the header (e.g. no "Next:" to read).
    @State private var notice: String?
    @State private var showReadAloud = false
    /// A running "hold the speaker" summary, and when it started.
    @State private var summaryTask: Task<Void, Never>?
    @State private var summaryStarted: Date?
    @State private var voice = VoiceInput()
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var sidebar: NavigationSplitViewVisibility = .all
    /// Remembered across launches.
    @AppStorage("sidebarHidden") private var sidebarHidden = false
    /// The iPad has tabs while no sidebar lists the sessions, until D7 is
    /// decided. The iPhone has none (docs/PLAN-focus.md D6).
    private let isPad = UIDevice.current.userInterfaceIdiom == .pad

    var body: some View {
        Group {
            if sizeClass == .regular {
                // iPad, full width (SPEC §5.9): window list beside the terminal.
                NavigationSplitView(columnVisibility: $sidebar) {
                    WindowSidebar(session: session)
                        .navigationTitle(session.server.displayName)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { session.showNewWindow = true } label: { Image(systemName: "plus") }
                                    .disabled(session.state != .connected)
                                    .accessibilityLabel("New session")
                            }
                        }
                } detail: {
                    VStack(spacing: 0) {
                        // A large iPhone on its side has this layout too.
                        header(sidebarToggle: true, tabs: isPad && sidebar == .detailOnly)
                        content
                    }
                    .toolbar(.hidden, for: .navigationBar)
                    .background(Color(Theme.background))
                }
                .navigationSplitViewStyle(.balanced)
                .onAppear { sidebar = sidebarHidden ? .detailOnly : .all }
                .onChange(of: sidebar) { _, value in sidebarHidden = value == .detailOnly }
            } else {
                VStack(spacing: 0) {
                    header(sidebarToggle: false, tabs: isPad)
                    content
                }
            }
        }
        .background(Color(Theme.background))
        .background { ShortcutKeys(session: session, toggleSidebar: toggleSidebar) }
        .sheet(isPresented: $session.showNewWindow) {
            StartSheet(session: session, agents: agents)
        }
        .sheet(item: $session.composeRequest) { request in
            ComposeSheet(session: session, page: request.page, text: request.text,
                         dictated: request.dictated ? request.text : nil)
        }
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
            AgentSwitcher(session: session) { showBoard = true }
        }
        .sessionActions($actions, session: session)
        .sheet(isPresented: $showFiles) {
            NavigationStack {
                FilesView(session: session).toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showFiles = false } }
                }
            }
        }
        // Full screen: an iPad needs the width for 3 columns.
        .fullScreenCover(isPresented: $showBrowser) {
            BrowserScreen(session: session) { showBrowser = false }
        }
        .fullScreenCover(isPresented: $showBoard) {
            BoardScreen(session: session, agents: agents) { showBoard = false }
        }
        .onChange(of: model.boardRequested, initial: true) { _, requested in
            guard requested else { return }
            model.boardRequested = false
            showBoard = true
        }
        .fullScreenCover(isPresented: $showLogbook) {
            LogbookScreen(session: session) { showLogbook = false }
        }
        .onAppear {
            if agents == nil {
                agents = Agents(hosts: { [session] in session.directHosts() }, log: { [session] in session.log.add($0) })
            }
        }
        .sheet(isPresented: $showLog) {
            NavigationStack {
                DebugLogView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { showLog = false } }
                }
            }
        }
    }

    private var sidebarToggleButton: some View {
        Button(action: toggleSidebar) {
            Image(systemName: "sidebar.left").font(.title3)
        }
        .accessibilityLabel(sidebar == .detailOnly ? "Show sidebar" : "Hide sidebar")
    }

    /// One row: back and the session's title (or Home's heading) on the
    /// left; speaker and ⋯ on the right. On the iPad the ring as tabs under
    /// it (PLAN-ui-cleanup U1, PLAN-focus §3.3, D6).
    private func header(sidebarToggle: Bool, tabs: Bool) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                if sidebarToggle { sidebarToggleButton }
                // Connected needs no sign; the banner over the terminal
                // says what else is going on.
                if session.state != .connected {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                }
                mmTitle
                Spacer(minLength: 4)
                if let page = session.currentWindow {
                    if page.transcript != nil { readButton(page) }
                    speakerButton
                }
                // In a session: ⋯ → New session….
                if session.currentWindow == nil {
                    Button { withAnimation { byMachine.toggle() } } label: {
                        Image(systemName: "server.rack").font(.title3)
                            .foregroundStyle(byMachine ? Theme.accent : .secondary)
                    }
                    .accessibilityLabel(byMachine ? "Show by need" : "Show by machine")
                    Button { session.showNewWindow = true } label: {
                        Image(systemName: "plus").font(.title3)
                    }
                    .disabled(session.state != .connected || session.machines.isEmpty)
                    .accessibilityLabel("New session")
                }
                moreMenu
            }
            .padding(.horizontal, 12)
            if tabs, !session.windows.isEmpty, session.currentWindow != nil {
                WindowTabs(session: session)
            }
            if session.currentWindow != nil { NextBar(session: session) }
        }
        .padding(.top, 4)
        .padding(.bottom, session.currentWindow != nil && session.nextAsking != nil ? 0 : 6)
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
            }
            Section {
                Button(boardTitle, systemImage: "checklist") { showBoard = true }.disabled(!ready)
                Button("Logbook", systemImage: "book.pages") { showLogbook = true }.disabled(!ready)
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
        } else {
            VStack(alignment: .leading, spacing: 1) {
                hello.font(.caption)
                Text(session.machines.isEmpty ? session.server.displayName : session.feed.headline)
                    .font(.title2.weight(.bold)).lineLimit(1)
            }
        }
    }

    private var hello: some View {
        Text("Hi Isabel 👋").fontWeight(.semibold).foregroundStyle(Theme.accent).lineLimit(1)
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

    /// Tap: read the last "Next:" line. Hold: summarize Claude's whole
    /// last reply on the summary model, then read that. Tap again to stop
    /// or cancel.
    private var speakerButton: some View {
        let busy = summaryTask != nil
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
        if let task = summaryTask {
            task.cancel()
            summaryTask = nil
            summaryStarted = nil
            return
        }
        speakNext()
    }

    private func summarizeReply() {
        guard summaryTask == nil, let page = session.currentWindow else { return }
        Speaker.shared.stop()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        summaryStarted = Date()
        summaryTask = Task {
            defer {
                summaryTask = nil
                summaryStarted = nil
            }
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
        guard summaryTask == nil, let page = session.currentWindow else { return }
        // Under summaryTask so the button spins while the voice is fetched
        // (about a second) and a tap cancels it.
        summaryTask = Task {
            defer { summaryTask = nil }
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
            HomeView(session: session) { showBoard = true }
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
                    CopilotView(session: session, page: page)
                        .transition(.opacity)
                } else {
                    // The terminals stay under the page: attached, and at
                    // the right size.
                    WindowPager(session: session)
                        .overlay {
                            if reading, let page = session.currentWindow, let key = page.transcript {
                                ReadView(session: session, page: page, key: key).id(key).transition(.opacity)
                            }
                        }
                }
            }
                // What is on a page can be read without a connection.
                .overlay { if session.state != .connected, !reading { Color.black.opacity(0.3) } }
                .allowsHitTesting(session.state == .connected || reading)
                .animation(.snappy, value: session.copilotMode)
            if let page = session.currentWindow, session.state == .connected {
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
                    .transition(.opacity)
            }
        }
        .animation(.snappy, value: voice.state)
        .overlay(alignment: .top) { topToast }
        .task(id: session.visit) { await session.followVisit() }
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
            } else if let started = summaryStarted {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Label("Summarizing Claude's reply… \(Int(context.date.timeIntervalSince(started))) s · tap 🔊 to cancel",
                          systemImage: "text.badge.checkmark")
                        .monospacedDigit()
                        .toast()
                }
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
        [session.state == .connected ? "" : "state", session.bellBanner?.name ?? "", summaryStarted == nil ? "" : "summary",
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

/// The iPad's, while its sidebar is hidden.
struct WindowTabs: View {
    @Bindable var session: SessionController

    /// A tab is a hint; the header has the whole title.
    private func short(_ title: String) -> String {
        title.count > 22 ? title.prefix(20).trimmingCharacters(in: .whitespaces) + "…" : title
    }

    @State private var renaming: WindowPage?
    @State private var newName = ""
    @State private var closing: WindowPage?
    @State private var nicknaming: NicknameTarget?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(session.ring) { page in
                        let selected = page.id == session.currentWindowID
                        Button { session.currentWindowID = page.id } label: {
                            HStack(spacing: 4) {
                                if page.hasBell {
                                    Circle().fill(.red).frame(width: 6, height: 6)
                                } else if page.hasActivity {
                                    Circle().fill(Theme.accent).frame(width: 6, height: 6)
                                }
                                if let agent = session.preset(for: page).profile {
                                    AgentMark(profile: agent, size: 13)
                                }
                                Text(short(session.title(for: page))).font(.caption)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(selected ? Theme.accent.opacity(0.25) : Color.clear, in: Capsule())
                            .overlay(Capsule().stroke(selected ? Theme.accent : Color.secondary.opacity(0.3)))
                        }
                        .buttonStyle(.plain)
                        .id(page.id)
                        .contextMenu {
                            if let link = page.mm {
                                Button("Rename…") { nicknaming = .session(machine: link.machine, name: link.name) }
                            }
                            Button("Rename on Machine…") { newName = page.name; renaming = page }
                            Button("New session…") { session.showNewWindow = true }
                            Button("End session…", role: .destructive) { closing = page }
                        }
                    }
                    Button { session.showNewWindow = true } label: {
                        Image(systemName: "plus").font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .overlay(Capsule().stroke(Color.secondary.opacity(0.3)))
                    }
                    .buttonStyle(.plain)
                    .disabled(session.state != .connected)
                }
                .padding(.horizontal, 12)
            }
            .alert("Rename on machine", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Rename") { if let page = renaming { session.renameWindow(page, to: newName) } }
                Button("Cancel", role: .cancel) {}
            }
            .nicknameAlert($nicknaming)
            .confirmationDialog("End \(closing?.displayName ?? "")?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }), titleVisibility: .visible) {
                Button("End session", role: .destructive) { if let page = closing { session.closeWindow(page) } }
            } message: {
                Text("This stops the program in the session, on \(closing?.mm?.machine ?? "its machine").")
            }
            .onChange(of: session.currentWindowID) { _, id in
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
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
            ForEach(session.windows) { page in
                let current = page.id == session.currentWindowID
                TerminalPane(host: page.terminal)
                    .opacity(current ? 1 : 0)
                    .allowsHitTesting(current)
                    .accessibilityHidden(!current)
            }
        }
        .onChange(of: session.currentWindowID) {
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }
}

/// iPad sidebar: the session's windows, with activity and bell dots.
struct WindowSidebar: View {
    @Bindable var session: SessionController

    var body: some View {
        List(selection: $session.currentWindowID) {
            ForEach(session.windows) { page in
                HStack(spacing: 8) {
                    if page.hasBell {
                        Circle().fill(.red).frame(width: 7, height: 7)
                    } else if page.hasActivity {
                        Circle().fill(Theme.accent).frame(width: 7, height: 7)
                    } else {
                        Color.clear.frame(width: 7, height: 7)
                    }
                    if let agent = session.preset(for: page).profile {
                        AgentMark(profile: agent, size: 18)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.title(for: page)).lineLimit(1)
                        Text(session.place(of: page)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                }
                .tag(Optional(page.id))
            }
        }
        .listStyle(.sidebar)
    }
}

/// Hardware-keyboard shortcuts (SPEC §5.9). Invisible buttons, so the
/// shortcuts work and show in the ⌘-hold overlay; everything else goes to
/// the terminal.
struct ShortcutKeys: View {
    let session: SessionController
    let toggleSidebar: () -> Void

    var body: some View {
        Group {
            Button("Previous window") { session.switchWindow(next: false) }.keyboardShortcut("[", modifiers: .command)
            Button("Next window") { session.switchWindow(next: true) }.keyboardShortcut("]", modifiers: .command)
            ForEach(1..<10) { n in
                Button("Window \(n)") { session.selectWindow(at: n - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command)
            }
            Button("New session") { session.showNewWindow = true }.keyboardShortcut("t", modifiers: .command)
            Button("Compose") {
                if let page = session.currentWindow { session.composeRequest = ComposeRequest(page: page, text: "") }
            }.keyboardShortcut("k", modifiers: .command)
            Button("Page or terminal") {
                if let page = session.currentWindow, page.transcript != nil { session.setReading(!session.isReading(page), page) }
            }.keyboardShortcut("r", modifiers: .command)
            Button("Toggle sidebar", action: toggleSidebar).keyboardShortcut("\\", modifiers: .command)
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
    func toast(tint: Color? = nil) -> some View {
        font(.subheadline.weight(.semibold))
            .lineLimit(2)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background {
                if let tint {
                    Capsule().fill(tint.opacity(0.9))
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .padding(.top, 8).padding(.horizontal, 16)
    }
}
