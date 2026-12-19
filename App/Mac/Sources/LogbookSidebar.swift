import SwiftUI

/// The sidebar's one Logbook row (PLAN-logbook-v2 D1): what needs the
/// owner and what runs. A click opens the Logbook window.
struct LogbookRow: View {
    @Environment(Logbook.self) private var logbook
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        PlaceRow(title: "Logbook", systemImage: "book.pages", caption: caption, alert: needYou > 0) {
            openWindow(id: "logbook")
        }
        .help("Every agent session, by project (⌘⇧L)")
    }

    private var needYou: Int { logbook.sessions.filter { logbook.state($0) == "needs-you" }.count }

    private var caption: String {
        if let error = logbook.error, logbook.sessions.isEmpty { return error }
        let running = logbook.sessions.filter(\.isLive).count
        let busy = logbook.sessions.filter { $0.status == "busy" }.count
        var parts: [String] = []
        if needYou > 0 { parts.append("\(needYou) need\(needYou == 1 ? "s" : "") you") }
        parts.append("\(running) running")
        if busy > 0 { parts.append("\(busy) busy") }
        return parts.joined(separator: " · ")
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
/// Board, Logbook and Agents windows do to show a terminal.
@MainActor
func showInMainWindow(_ ref: SessionRef, fleet: Fleet, openWindow: OpenWindowAction) {
    let others = ["Board", "Logbook", "Agents", "Debug Log", "Send Files"]
    let main = NSApp.windows.first { $0.isVisible && !others.contains($0.title) && $0.contentView != nil }
    if let main {
        fleet.requestedRef = ref
        main.makeKeyAndOrderFront(nil)
    } else {
        openWindow(value: ref)
    }
}

/// The Agents window (⌘⇧A, PLAN-ui-cleanup M3): beside the terminals, as
/// the Board and the Logbook are.
struct AgentsScene: View {
    @Environment(Fleet.self) private var fleet
    @Environment(Logbook.self) private var logbook
    @Environment(Agents.self) private var agents
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        AgentsPage(agents: agents, title: { logbook.title(for: $0) }) { agent in
            showInMainWindow(SessionRef(machine: agent.machine, name: agent.mmSession), fleet: fleet, openWindow: openWindow)
        }
        .frame(minWidth: 560, minHeight: 420)
    }
}

/// The Logbook window's content on the Mac: Show Terminal brings a main
/// window forward with the session.
struct LogbookScene: View {
    @Environment(Fleet.self) private var fleet
    @Environment(Logbook.self) private var logbook
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        LogbookWindow(logbook: logbook, machines: fleet.machines) { session in
            showInMainWindow(SessionRef(machine: session.key.machine, name: session.mmSession), fleet: fleet, openWindow: openWindow)
        }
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
