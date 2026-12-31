import SwiftUI

/// The sidebar's one Logbook row (PLAN-logbook-v2 D1): what runs. What needs
/// the owner is in the list under it. A click opens the Logbook window.
struct LogbookRow: View {
    @Environment(Logbook.self) private var logbook
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        PlaceRow(title: "Logbook", systemImage: "book.pages", caption: caption) {
            openWindow(id: "logbook")
        }
        .help("Every agent session, by project (⌘⇧L)")
    }

    private var caption: String {
        if let error = logbook.error, logbook.sessions.isEmpty { return error }
        let running = logbook.sessions.filter(\.isLive).count
        let busy = logbook.sessions.filter { $0.status == "busy" }.count
        return "\(running) running" + (busy > 0 ? " · \(busy) busy" : "")
    }
}

/// A place at the top of the sidebar (PLAN-ui-cleanup M1): Board, Agents,
/// Logbook. A click opens its window.
struct PlaceRow<Trailing: View>: View {
    let title: String
    let systemImage: String
    let caption: String
    var alert = false
    let open: () -> Void
    @ViewBuilder var trailing: Trailing

    init(title: String, systemImage: String, caption: String, alert: Bool = false,
         open: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.systemImage = systemImage
        self.caption = caption
        self.alert = alert
        self.open = open
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(caption).font(.caption).foregroundStyle(alert ? .orange : .secondary).lineLimit(1)
            }
            Spacer()
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.horizontal, 4).padding(.vertical, 2)
        .onTapGesture(perform: open)
    }
}

/// Brings a main window forward with the session, or opens one: what the
/// Board and Logbook windows do to show a terminal.
@MainActor
func showInMainWindow(_ ref: SessionRef, fleet: Fleet, openWindow: OpenWindowAction) {
    // Each other scene's window has the scene's id. (Titles are free text.)
    let others = ["board", "logbook", "log", "send", "com_apple_SwiftUI_Settings_window"]
    let main = NSApp.orderedWindows.first {
        $0.isVisible && $0.canBecomeMain && !others.contains($0.identifier?.rawValue ?? "")
    }
    if let main {
        fleet.requestedRef = ref
        main.makeKeyAndOrderFront(nil)
    } else {
        openWindow(value: ref)
    }
}

/// The Logbook window's content on the Mac: Show Terminal brings a main
/// window forward with the session.
struct LogbookScene: View {
    @Environment(Fleet.self) private var fleet
    @Environment(Logbook.self) private var logbook
    @Environment(Agents.self) private var agents
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        LogbookWindow(logbook: logbook, machines: fleet.machines) { session in
            showInMainWindow(SessionRef(machine: session.key.machine, name: session.mmSession), fleet: fleet, openWindow: openWindow)
        }
        .environment(\.rankedSessions, fleet.feed.picks)
        .environment(\.opinionDesk, OpinionDesk(desk: fleet, agents: agents) { machine, name in
            showInMainWindow(SessionRef(machine: machine, name: name), fleet: fleet, openWindow: openWindow)
        })
        .frame(minWidth: 760, minHeight: 420)
        .task(id: fleet.phase) {
            guard fleet.phase == .ready else { return }
            await logbook.watch()
        }
        // The main window's sidebar turns Logbook notices into these.
        .overlay(alignment: .bottom) {
            if let notice = fleet.notice {
                Text(notice)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 16)
                    .transition(.opacity)
            }
        }
        .animation(.default, value: fleet.notice)
    }
}
