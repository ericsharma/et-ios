import AppKit
import ETCore
import SwiftUI
import UserNotifications

@main
struct ETMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var fleet: Fleet
    @State private var setup: Setup
    @State private var files: SharedFiles
    @State private var logbook: Logbook
    @State private var agents: Agents
    @Environment(\.openWindow) private var openWindow

    init() {
        let fleet = Fleet()
        _fleet = State(initialValue: fleet)
        let setup = Setup(fleet: fleet)
        _setup = State(initialValue: setup)
        // Before application(_:open:) on a launch by Open With.
        AppDelegate.fleet = fleet
        AppDelegate.setup = setup
        let files = SharedFiles(hosts: { fleet.directHosts() }, log: { fleet.log.add($0) })
        _files = State(initialValue: files)
        let logbook = fleet.logbook
        _logbook = State(initialValue: logbook)
        let agents = Agents(hosts: { fleet.directHosts() }, log: { fleet.log.add($0) })
        _agents = State(initialValue: agents)
        // Sparkle checks on its own schedule, once this build names its
        // appcast and key; until then nothing starts.
        _ = Updates.shared
        #if DEBUG
        DebugHooks.logbook = logbook
        DebugHooks.agents = agents
        #endif
        #if DEBUG
        if CommandLine.arguments.contains("--offscreen") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let root = if let ref = DebugHooks.viewOnly { AnyView(ViewOnlyWindow(ref: ref)) } else { AnyView(MainWindow(initial: nil)) }
                DebugHooks.offscreen(root.environment(fleet).environment(setup).environment(files).environment(logbook).environment(agents), fleet: fleet, setup: setup)
            }
        }
        #endif
    }

    var body: some Scene {
        // ⌘N: a new window; "Open in New Window" passes the session.
        WindowGroup("E.T.", id: MenuBarView.mainScene, for: SessionRef.self) { $ref in
            MainWindow(initial: ref)
                .environment(fleet)
                .environment(setup)
                .environment(files)
                .environment(logbook)
                .environment(agents)
                .onAppear {
                    started()
                    #if DEBUG
                    DebugHooks.run(fleet)
                    #endif
                }
        }
        .defaultSize(width: 1100, height: 700)
        // AppDelegate.application(_:open:) takes the URLs; each scene only
        // names the ones it opens for, or SwiftUI opens a window here per file.
        .handlesExternalEvents(matching: ["et:"])
        .commands { ETCommands(fleet: fleet) }

        // Open View Only: a session that this window only watches (plans/007).
        WindowGroup("View Only", id: ViewOnlyWindow.scene, for: SessionRef.self) { $ref in
            ViewOnlyWindow(ref: ref)
                .environment(fleet)
                .environment(setup)
                .environment(files)
                .environment(logbook)
                .environment(agents)
                .onAppear { started() }
        }
        .defaultSize(width: 900, height: 600)
        .handlesExternalEvents(matching: [])

        Settings {
            SettingsView()
                .environment(fleet)
                .environment(setup)
        }

        // Files dropped on the Dock icon or opened with E.T. in Finder (all of
        // them in this one window); a cold launch may show only this window.
        Window("Send Files", id: "send") {
            SendFilesWindow()
                .environment(fleet)
                .onAppear { started() }
        }
        .windowResizability(.contentSize)
        .handlesExternalEvents(matching: ["file:"])

        // PLAN-logbook-v2 D2: beside the terminals, not in place of them.
        Window("Logbook", id: "logbook") {
            LogbookScene()
                .environment(fleet)
                .environment(logbook)
        }
        .defaultSize(width: 1200, height: 760)
        .keyboardShortcut("l", modifiers: [.command, .shift])
        .handlesExternalEvents(matching: [])

        // PLAN-board: the tasks, the agents and their usage, beside the
        // terminals.
        Window("Board", id: "board") {
            BoardScene()
                .environment(fleet)
                .environment(agents)
        }
        .defaultSize(width: 720, height: 760)
        .keyboardShortcut("b", modifiers: [.command, .shift])
        .handlesExternalEvents(matching: [])

        Window("Debug Log", id: "log") {
            LogView()
                .environment(fleet)
        }
        .defaultSize(width: 800, height: 500)
        .handlesExternalEvents(matching: [])

        // What waits for the owner, answered from the menu bar (plans/007).
        // Always there: `isInserted:` bound to @AppStorage here made SwiftUI
        // rebuild the scenes without end (no window drew).
        MenuBarExtra {
            MenuBarView()
                .environment(fleet)
        } label: {
            MenuBarLabel()
                .environment(fleet)
        }
        .menuBarExtraStyle(.window)
    }

    private func started() {
        AppDelegate.fleet = fleet
        AppDelegate.openWindow = openWindow
        if !AppDelegate.setupStarted {
            AppDelegate.setupStarted = true
            setup.start()
        }
        // A link or a notification that started the app.
        if let route = AppDelegate.pendingRoute {
            AppDelegate.pendingRoute = nil
            showRoute(route, fleet: fleet, openWindow: openWindow)
        }
    }
}

/// A place on the Mac (plans/003): a session in a main window, the Board or
/// the Logbook in its own window, a pairing link in Setup.
@MainActor
func showRoute(_ route: AppRoute, fleet: Fleet, openWindow: OpenWindowAction) {
    switch route {
    case .home:
        NSApp.activate()
    case .board, .boardTask, .boardChanges, .boardConfirm:
        fleet.boardRequest = route
        openWindow(id: "board")
    case .logbook(let machine, let session):
        fleet.logbook.open(machine: machine, mmSession: session)
        openWindow(id: "logbook")
    case .session(let machine, let session):
        showInMainWindow(SessionRef(machine: machine, name: session), fleet: fleet, openWindow: openWindow)
    case .pair(let url):
        AppDelegate.setup?.receive(link: url.absoluteString)
    case .file:
        // A file for a device (etd's Inbox): the Mac is a machine, with none.
        NSApp.activate()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static weak var fleet: Fleet?
    @MainActor static var setupStarted = false
    @MainActor static weak var setup: Setup?
    @MainActor static var openWindow: OpenWindowAction?
    /// A place to show once the first window can open others.
    @MainActor static var pendingRoute: AppRoute?

    /// Dock drops, Finder Open With and et:// links. Several files come in
    /// one call (onOpenURL would see only the first).
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls where url.scheme?.lowercased() == "et" {
                // A link that is not a place: Setup's Join field says what is wrong.
                AppDelegate.show(AppRoute(url: url) ?? .pair(url))
            }
            let files = urls.filter(\.isFileURL)
            guard let fleet = AppDelegate.fleet, !files.isEmpty else { return }
            fleet.log.add("Opened \(files.count) file(s) to send")
            fleet.queueSend(files)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            NSLog("ETMAC windows: %@", "\(NSApp.windows.map { "\(type(of: $0)) visible=\($0.isVisible) frame=\($0.frame)" })")
        }
    }

    /// A tapped notification: a bell's session (`machine`, `session`), or a
    /// Board notification's task or Confirm, as on the iPhone.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        var route = AppRoute(push: info)
        if route == nil, let machine = info["machine"] as? String, let session = info["session"] as? String,
           AppRoute.isName(machine), AppRoute.isSessionName(session) {
            route = .session(machine: machine, session: session)
        }
        guard let route else { return }
        await MainActor.run {
            NSApp.activate()
            AppDelegate.show(route)
        }
    }

    /// None yet: a link or a tap has started the app, and its first window
    /// takes the place (`started`). A session goes to that window directly.
    @MainActor private static func show(_ route: AppRoute) {
        guard let fleet, let openWindow else {
            if case .session(let machine, let session) = route, let fleet {
                fleet.requestedRef = SessionRef(machine: machine, name: session)
            } else if case .pair(let url) = route, let setup {
                setup.receive(link: url.absoluteString)
            } else {
                pendingRoute = route
            }
            return
        }
        showRoute(route, fleet: fleet, openWindow: openWindow)
    }
}
