import EtLink
import ETCore
import SwiftUI

/// Home by machine (the header's button; docs/PLAN-focus.md §3.1): the same
/// sessions, the hub first, each machine's in the order of need; machines
/// with none on one line at the end. Long-press a machine's name to rename
/// it on this device.
struct MachinesView: View {
    let session: SessionController
    @State private var actions = SessionActions()

    var body: some View {
        List {
            if let missing = session.mmMissing {
                ClosedSessions(session: session, checkpoint: missing.checkpoint, closed: missing.sessions)
            }
            ForEach(session.machines.filter { $0.error != nil || $0.connecting || !$0.sessions.isEmpty }) { machine in
                Section {
                    if machine.connecting {
                        Text("Connecting…").font(.footnote).foregroundStyle(.secondary)
                    } else if let error = machine.error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                    ForEach(session.feed.rows.filter { $0.machine == machine.name }) { row in
                        Button { session.openMm(machine: row.machine, name: row.name) } label: {
                            HomeRow(row: row, here: session.isOpen(row), machine: false)
                        }
                        .tint(.primary)
                        .contextMenu { actions.menu($actions, session: session, machine: row.machine, name: row.name) }
                        .openRow(session.isOpen(row))
                    }
                } header: {
                    Text(Nicknames.shared.machine(machine.name))
                        .contextMenu {
                            Button("Rename…", systemImage: "pencil") { actions.nicknaming = .machine(machine.name) }
                        }
                }
            }
            // Machines with nothing running: one line, not a section each.
            let idle = session.machines.filter { $0.error == nil && !$0.connecting && $0.sessions.isEmpty }
            if !idle.isEmpty {
                Section {
                } footer: {
                    Text("No sessions on \(idle.map { Nicknames.shared.machine($0.name) }.formatted(.list(type: .and))). Start one with +.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .onScrollPhaseChange { _, phase in
            session.feed.hold = phase != .idle
            if phase == .idle { session.rerank() }
        }
        .refreshable {
            await session.refreshMachines()
            await session.newsInSession()
        }
        .sessionActions($actions, session: session)
        .task {
            while !Task.isCancelled {
                if session.state == .connected { await session.newsInSession() }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .onDisappear { session.feed.hold = false }
    }
}

/// What a long-press on a session can do, and its dialogs: a message to its
/// agent, rename (on this device or on the machine), open view-only, end.
struct SessionActions {
    struct Target: Identifiable {
        let machine: String
        let name: String
        var id: String { machine + "/" + name }
    }

    var renaming: Target?
    var newName = ""
    var ending: Target?
    var nicknaming: NicknameTarget?
    var messaging: Target?
    var moving: MoveTarget?
    /// A managed session to close (plans/012).
    var closing: Target?

    @MainActor @ViewBuilder
    func menu(_ actions: Binding<SessionActions>, session: SessionController, machine: String, name: String) -> some View {
        if Live.isManaged(name) {
            managedMenu(actions, session: session, machine: machine, name: name)
        } else {
            terminalMenu(actions, session: session, machine: machine, name: name)
        }
    }

    /// A managed session has no terminal: no view-only, rename on the
    /// machine, move or end, but Close while it runs.
    @MainActor @ViewBuilder
    private func managedMenu(_ actions: Binding<SessionActions>, session: SessionController, machine: String, name: String) -> some View {
        Button("Rename…", systemImage: "pencil") {
            actions.wrappedValue.nicknaming = .session(machine: machine, name: name)
        }
        if session.logbook.newest(machine: machine, mmSession: name) != nil {
            Button("Open in Logbook", systemImage: "book.pages") {
                session.requested = .logbook(machine: machine, session: name)
            }
        }
        Button("Copy name", systemImage: "doc.on.doc") { Clipboard.copy(machine + "/" + name) }
        if session.feed.live.session(machine: machine, name: name)?.can(.close) == true {
            Button("Close…", systemImage: "xmark.circle", role: .destructive) {
                actions.wrappedValue.closing = Target(machine: machine, name: name)
            }
        }
    }

    @MainActor @ViewBuilder
    private func terminalMenu(_ actions: Binding<SessionActions>, session: SessionController, machine: String, name: String) -> some View {
        if session.feed.isOnBoard(machine: machine, name: name) {
            Button("Message…", systemImage: "text.bubble") {
                actions.wrappedValue.messaging = Target(machine: machine, name: name)
            }
        }
        Button("Rename…", systemImage: "pencil") {
            actions.wrappedValue.nicknaming = .session(machine: machine, name: name)
        }
        Button("Rename on Machine…", systemImage: "server.rack") {
            actions.wrappedValue.newName = name
            actions.wrappedValue.renaming = Target(machine: machine, name: name)
        }
        Button("Open view-only", systemImage: "eye") {
            session.openMm(machine: machine, name: name, readOnly: true)
        }
        // iPad: beside the session that is open (plans/008).
        if let pinned = session.pinnedWindow?.mm, pinned.machine == machine, pinned.name == name {
            Button("Unpin", systemImage: "rectangle") { session.unpin() }
        } else if session.canPin, let current = session.currentWindow?.mm, current.machine != machine || current.name != name {
            Button("Pin beside", systemImage: "rectangle.split.2x1") { session.pinBeside(machine: machine, name: name) }
        }
        if session.logbook.newest(machine: machine, mmSession: name) != nil {
            Button("Open in Logbook", systemImage: "book.pages") {
                session.requested = .logbook(machine: machine, session: name)
            }
        }
        Button("Copy name", systemImage: "doc.on.doc") { Clipboard.copy(machine + "/" + name) }
        if session.machines.count > 1 {
            Button("Move to…", systemImage: "arrow.right.arrow.left") {
                actions.wrappedValue.moving = MoveTarget(machine: machine, name: name)
            }
        }
        Button("End…", systemImage: "xmark.circle", role: .destructive) {
            actions.wrappedValue.ending = Target(machine: machine, name: name)
        }
    }
}

extension View {
    /// The dialogs of `SessionActions.menu`.
    func sessionActions(_ actions: Binding<SessionActions>, session: SessionController) -> some View {
        modifier(SessionActionDialogs(actions: actions, session: session))
    }
}

private struct SessionActionDialogs: ViewModifier {
    @Binding var actions: SessionActions
    let session: SessionController

    func body(content: Content) -> some View {
        let (renaming, ending) = (actions.renaming, actions.ending)
        content
            .nicknameAlert($actions.nicknaming)
            .sheet(item: $actions.messaging) { target in
                BoardComposeSheet(title: "To \(session.feed.row(machine: target.machine, name: target.name)?.displayTitle ?? target.name)") {
                    await session.message(machine: target.machine, name: target.name, $0)
                }
            }
            .sheet(item: $actions.moving) { target in
                MoveSheet(target: target, machines: session.machines.map(\.name).filter { $0 != target.machine }) {
                    try await session.run($0, on: $1)
                }
            }
            .alert("Rename on \(renaming?.machine ?? "machine")", isPresented: Binding(get: { actions.renaming != nil }, set: { if !$0 { actions.renaming = nil } })) {
                TextField("Name", text: $actions.newName)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Rename") { if let t = renaming { session.renameMm(machine: t.machine, name: t.name, to: actions.newName) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every device sees the new name.")
            }
            .confirmationDialog("End \(ending?.name ?? "")?", isPresented: Binding(get: { actions.ending != nil }, set: { if !$0 { actions.ending = nil } }),
                                titleVisibility: .visible) {
                Button("End session", role: .destructive) { if let t = ending { session.endMm(machine: t.machine, name: t.name) } }
            } message: {
                Text("This stops the program in \(ending?.name ?? "the session") on \(ending?.machine ?? "its machine").")
            }
            .confirmationDialog("Close this managed Pi?", isPresented: Binding(get: { actions.closing != nil }, set: { if !$0 { actions.closing = nil } }),
                                titleVisibility: .visible) {
                Button("Close", role: .destructive) { if let t = actions.closing { session.closeManaged(machine: t.machine, name: t.name) } }
            } message: {
                Text(ManagedWords.close)
            }
    }
}

/// Sessions the hub's checkpoint has that are not running: one row, Restore
/// at hand, the list behind the disclosure. Swipe hides them.
struct ClosedSessions: View {
    let session: SessionController
    let checkpoint: MmCheckpoint
    let closed: [MmCheckpoint.Saved]
    @State private var expanded = false

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(closed, id: \.target) { saved in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(saved.target).font(.callout.monospaced())
                        Text(saved.command).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Button("Hide", systemImage: "eye.slash") { session.hideMissing() }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(closed.count) closed session\(closed.count == 1 ? "" : "s")")
                        Text("Saved \(checkpoint.savedAgo) ago · \(closed.map(\.target).joined(separator: ", "))")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if session.mmRestoring {
                        ProgressView()
                    } else {
                        Button("Restore") { session.restoreCheckpoint() }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
                .swipeActions { Button("Hide", systemImage: "eye.slash") { session.hideMissing() } }
            }
        } footer: {
            if expanded {
                Text("From the checkpoint \(session.hubName ?? "the hub") saves every 15 minutes. Restore starts these again; running sessions are left alone.")
            }
        }
    }
}
