import ETCore
import QuickLook
import SwiftUI

/// ⋯ → Files (PLAN-files §4.7): every file sent to any machine, newest
/// first. Tap for Quick Look; the menu types it into a session, sends it on,
/// copies its path or deletes it. Above them, what the share sheet left
/// for the app to send, with Retry and Discard, and what agents sent to
/// this device (plans/006).
struct FilesView: View {
    let session: SessionController
    /// A pushed file to fetch and show.
    var opening: ReceivedRequest?
    @State private var files: SharedFiles
    @State private var received: ReceivedFiles
    @State private var picking: SharedFilePick?
    /// A received file for Save to Files.
    @State private var exporting: ReceivedFile?

    init(session: SessionController, opening: ReceivedRequest? = nil) {
        self.session = session
        self.opening = opening
        _files = State(initialValue: SharedFiles(hosts: { session.directHosts() }, log: { session.log.add($0) }))
        _received = State(initialValue: ReceivedFiles(hosts: { session.directHosts() }, log: { session.log.add($0) }))
    }

    var body: some View {
        List {
            outbox
            ReceivedSection(received: received, exporting: $exporting)
            if files.items.isEmpty {
                Text(files.loading ? "Loading…" : "No files yet. Send one with the paperclip, or from the share sheet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(files.items) { item in
                Button { if !item.isDir { files.open(item) } } label: {
                    SharedFileRow(item: item, progress: files.busy[item.id])
                }
                .buttonStyle(.plain)
                .contextMenu {
                    SharedFileActions(item: item, files: files, machines: session.machines, picking: $picking)
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { files.delete(item) }
                    Button("Send to…") { picking = SharedFilePick(item: item, kind: .machine) }
                    Button("Type…") { picking = SharedFilePick(item: item, kind: .session) }.tint(Theme.accent)
                }
            }
            if !files.unanswered.isEmpty {
                Section {
                    Text("Not answering: \(files.unanswered.joined(separator: ", "))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Files")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if files.loading { ProgressView() }
            }
        }
        .refreshable {
            files.reload()
            received.reload()
        }
        .quickLookPreview(Binding(get: { received.preview ?? files.preview }, set: {
            files.preview = $0
            received.preview = $0
        }))
        .sheet(item: $picking) { pick in
            SharedFilePicker(pick: pick, files: files, machines: session.machines)
                .environment(\.rankedSessions, session.feed.picks)
        }
        .receivedExporter($exporting, received: received)
        .overlay(alignment: .bottom) {
            if let notice = received.notice ?? files.notice {
                Text(notice)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 16)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(3))
                        if files.notice == notice { files.notice = nil }
                        if received.notice == notice { received.notice = nil }
                    }
            }
        }
        .task {
            files.reload()
            session.reloadOutbox()
        }
        .onChange(of: opening, initial: true) { _, request in
            if let request { received.opening = request }
            received.reload()
        }
        // A push can open Files before its machine is connected.
        .onChange(of: session.machines.map(\.name)) { received.reload() }
    }

    /// The share extension's outbox: each job, its state, Retry, Discard.
    @ViewBuilder private var outbox: some View {
        if !session.outbox.isEmpty || session.outboxError != nil {
            Section {
                if let error = session.outboxError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
                ForEach(session.outbox) { entry in
                    OutboxRow(entry: entry, failure: session.shareFailures[entry.id],
                              sending: session.shareJobsSending.contains(entry.id)) {
                        session.retryShare(entry)
                    }
                    .swipeActions {
                        Button("Discard", role: .destructive) { session.discardShare(entry) }
                    }
                    .contextMenu {
                        if session.shareFailures[entry.id] != nil {
                            Button("Retry", systemImage: "arrow.clockwise") { session.retryShare(entry) }
                        }
                        Button("Discard", systemImage: "trash", role: .destructive) { session.discardShare(entry) }
                    }
                }
            } header: {
                Text("From the share sheet")
            } footer: {
                Text("Too large for the share sheet: E.T. sends these once their machine is connected.")
            }
        }
    }
}

/// One outbox job: what, where, and why it waits; Retry after a failure.
private struct OutboxRow: View {
    let entry: OutboxEntry
    let failure: String?
    let sending: Bool
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray.and.arrow.up").foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.label ?? entry.id).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(failure == nil && entry.problem == nil ? Color.secondary : Color.orange)
                    .lineLimit(2)
            }
            Spacer()
            if failure != nil, !sending {
                Button("Retry", action: retry).buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        let place = entry.job.map { $0.machine + ($0.session.map { "/" + $0 } ?? "") } ?? "?"
        if sending { return "Sending to \(place)…" }
        if let failure { return "Failed: \(failure)" }
        if let problem = entry.problem { return problem }
        return "Waits for \(place)"
    }
}

