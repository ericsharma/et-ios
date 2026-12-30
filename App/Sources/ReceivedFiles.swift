import ETCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Files → Received (plans/006 Phase B): what agents send to this device
/// with `etd send <path> <device>` (etd 0.0.53). A file waits on the machine
/// that sent it for 7 days; a tap fetches it into the app's Received folder
/// and tells that machine `done`. Every machine is asked; an older etd
/// answers an error, and nothing of it is shown.
@MainActor @Observable
final class ReceivedFiles {
    /// On a machine, not here yet, newest first.
    private(set) var waiting: [InboxEntry] = []
    /// Here, newest sent first.
    private(set) var kept: [ReceivedFile] = []
    private(set) var loading = false
    /// Entries with a fetch running, with its progress (nil = unknown).
    private(set) var busy: [String: Double?] = [:]
    /// A fetched file to show in Quick Look.
    var preview: URL?
    /// The last action's result, for a short notice.
    var notice: String?
    /// A pushed file (`AppRoute.file`): fetched once its machine lists it.
    var opening: ReceivedRequest?

    let folder: ReceivedFolder
    @ObservationIgnored private let hosts: @MainActor () -> [String: IrohHost]
    @ObservationIgnored private let log: @MainActor (String) -> Void
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// The machines that answered the last time.
    @ObservationIgnored private var answered: Set<String> = []
    /// `done` is on its way for these.
    @ObservationIgnored private var telling: Set<String> = []

    init(hosts: @escaping @MainActor () -> [String: IrohHost], log: @escaping @MainActor (String) -> Void,
         folder: ReceivedFolder = ReceivedFolder(root: ReceivedFiles.root)) {
        self.hosts = hosts
        self.log = log
        self.folder = folder
    }

    /// Kept until the owner deletes them: not in Caches.
    nonisolated static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Received")
    }

    // MARK: - The list

    func reload() {
        kept = folder.files()
        guard loadTask == nil else { return }
        let hosts = hosts()
        guard !hosts.isEmpty else { return }
        loading = true
        loadTask = Task {
            defer {
                loading = false
                loadTask = nil
            }
            var lists: [String: [InboxEntry]] = [:]
            await withTaskGroup(of: (String, [InboxEntry]?).self) { group in
                for (name, host) in hosts {
                    group.addTask { (name, await Self.list(host)) }
                }
                for await (name, list) in group {
                    if let list { lists[name] = list }
                }
            }
            answered = Set(lists.keys)
            let kept = folder.files()
            let sorted = Inbox.sort(lists, kept: kept)
            self.kept = kept
            waiting = sorted.waiting
            for file in sorted.tell { tell(file) }
            openRequested()
        }
    }

    /// One machine's inbox, or nil if it fails (an etd before 0.0.53) or
    /// takes over 6 s.
    nonisolated private static func list(_ host: IrohHost) async -> [InboxEntry]? {
        await withTaskGroup(of: [InboxEntry]?.self) { group in
            group.addTask { try? await host.inbox() }
            group.addTask {
                try? await Task.sleep(for: .seconds(6))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// The pushed file: shown if it is here, fetched if its machine lists
    /// it; else its machine has not answered yet, or the file is gone.
    private func openRequested() {
        guard let request = opening else { return }
        let id = request.machine + ":" + request.file
        if let file = kept.first(where: { $0.id == id }) {
            opening = nil
            open(file)
        } else if let entry = waiting.first(where: { $0.id == id }) {
            opening = nil
            fetch(entry)
        } else if answered.contains(request.machine) {
            opening = nil
            notice = "That file is no longer on \(request.machine)"
        }
    }

    // MARK: - Actions

    /// Fetches it into the Received folder, tells its machine `done`, and
    /// shows it.
    func fetch(_ entry: InboxEntry) {
        guard busy[entry.id] == nil else { return }
        guard let host = hosts()[entry.machine] else {
            notice = "\(entry.machine) isn't connected"
            return
        }
        busy[entry.id] = .some(nil)
        log("Fetching \(entry.name) from \(entry.machine)")
        let id = entry.id
        Task {
            defer { busy[id] = nil }
            do {
                let into = try folder.folder(for: entry)
                let path = try await host.fetchInbox(entry, into: into.path) { done, total in
                    guard total > 0 else { return }
                    let fraction = Double(done) / Double(total)
                    Task { @MainActor in if self.busy[id] != nil { self.busy[id] = fraction } }
                }
                let file = try folder.keep(entry, at: path)
                waiting.removeAll { $0.id == id }
                kept = folder.files()
                tell(file)
                open(file)
            } catch {
                log("Fetching \(entry.name) failed: \(error)")
                notice = "Fetching \(entry.name) failed: \(SharedFiles.describe(error))"
            }
        }
    }

    /// Its machine forgets it: this device has it now. Asked again at the
    /// next reload when this fails.
    private func tell(_ file: ReceivedFile) {
        guard let host = hosts()[file.entry.machine], telling.insert(file.id).inserted else { return }
        Task {
            defer { telling.remove(file.id) }
            do {
                try await host.done(hash: file.entry.hash)
                try folder.markDone(file)
                kept = folder.files()
            } catch {
                log("\(file.entry.machine) not told that \(file.entry.name) is here: \(error)")
            }
        }
    }

    /// Not wanted: its machine forgets it, unfetched.
    func discard(_ entry: InboxEntry) {
        guard busy[entry.id] == nil, let host = hosts()[entry.machine] else {
            notice = "\(entry.machine) isn't connected"
            return
        }
        busy[entry.id] = .some(nil)
        let id = entry.id
        Task {
            defer { busy[id] = nil }
            do {
                try await host.done(hash: entry.hash)
                waiting.removeAll { $0.id == id }
                notice = "Discarded \(entry.name) on \(entry.machine)"
            } catch {
                notice = "Discarding \(entry.name) failed: \(SharedFiles.describe(error))"
            }
        }
    }

    /// Quick Look; a folder has none.
    func open(_ file: ReceivedFile) {
        guard !file.entry.isDir else {
            notice = "Quick Look shows files, not folders: Share it, or Save to Files"
            return
        }
        preview = folder.url(of: file)
    }

    /// From this device only: its machine has forgotten it already.
    func delete(_ file: ReceivedFile) {
        do {
            try folder.remove(file)
            notice = "Deleted \(file.entry.name)"
        } catch {
            notice = "Deleting \(file.entry.name) failed: \(error.localizedDescription)"
        }
        kept = folder.files()
    }
}

/// A file a push or a link names: `machine` as the session names machines.
struct ReceivedRequest: Equatable {
    var machine: String
    var file: String
}

/// Save to Files: the received file or folder as it is on the disk.
struct ReceivedDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .folder] }
    let url: URL

    init(url: URL) {
        self.url = url
    }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.featureUnsupported)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: url)
    }

    /// Its name keeps its extension: a type with an extension of its own
    /// would add it again.
    static func contentType(of file: ReceivedFile) -> UTType {
        file.entry.isDir ? .folder : .data
    }
}

/// The Received section of Files: waiting files (tap: fetch), then the
/// ones here (tap: Quick Look; Share, Save to Files, Delete). Save to Files
/// sets `exporting`; the list presents it (`receivedExporter`).
struct ReceivedSection: View {
    let received: ReceivedFiles
    @Binding var exporting: ReceivedFile?

    var body: some View {
        Section {
            if received.waiting.isEmpty && received.kept.isEmpty {
                Text(received.loading ? "Asking the machines…" : "Nothing received.").foregroundStyle(.secondary)
            }
            ForEach(received.waiting) { entry in
                Button { received.fetch(entry) } label: {
                    ReceivedRow(name: entry.name, isDir: entry.isDir, size: entry.size, sent: entry.sent,
                                place: "on \(entry.machine)", waiting: true, progress: received.busy[entry.id])
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Discard", role: .destructive) { received.discard(entry) }
                }
                .contextMenu {
                    Button("Fetch", systemImage: "arrow.down.circle") { received.fetch(entry) }
                    Button("Discard", systemImage: "trash", role: .destructive) { received.discard(entry) }
                }
            }
            ForEach(received.kept) { file in
                Button { received.open(file) } label: {
                    ReceivedRow(name: file.entry.name, isDir: file.entry.isDir, size: file.entry.size, sent: file.entry.sent,
                                place: "from \(file.entry.machine)", waiting: false, progress: nil)
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Delete", role: .destructive) { received.delete(file) }
                    Button("Save…") { exporting = file }.tint(Theme.accent)
                }
                .contextMenu { actions(file) }
            }
        } header: {
            Text("Received")
        } footer: {
            Text("Files that agents send to this \(UIDevice.current.model) with etd send (etd 0.0.53 or newer on their machine). They wait there for 7 days; a tap fetches one.")
        }
    }

    @ViewBuilder private func actions(_ file: ReceivedFile) -> some View {
        if !file.entry.isDir { Button("Quick Look", systemImage: "eye") { received.open(file) } }
        ShareLink(item: received.folder.url(of: file)) { Label("Share…", systemImage: "square.and.arrow.up") }
        Button("Save to Files…", systemImage: "folder") { exporting = file }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { received.delete(file) }
    }
}

extension View {
    /// Save to Files for the file that `exporting` names. On the list, not
    /// on a row or section: those come and go as the list scrolls.
    func receivedExporter(_ exporting: Binding<ReceivedFile?>, received: ReceivedFiles) -> some View {
        fileExporter(isPresented: Binding(get: { exporting.wrappedValue != nil }, set: { if !$0 { exporting.wrappedValue = nil } }),
                     document: exporting.wrappedValue.map { ReceivedDocument(url: received.folder.url(of: $0)) },
                     contentType: exporting.wrappedValue.map(ReceivedDocument.contentType) ?? .data,
                     defaultFilename: exporting.wrappedValue?.entry.name) { result in
            if case .failure(let error) = result { received.notice = "Not saved: \(error.localizedDescription)" }
            exporting.wrappedValue = nil
        }
    }
}

/// One received file: name, where, when, size; a waiting one has a cloud,
/// and progress while it is fetched.
private struct ReceivedRow: View {
    let name: String
    let isDir: Bool
    let size: UInt64
    let sent: Date
    let place: String
    let waiting: Bool
    let progress: Double??

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: waiting ? "icloud.and.arrow.down" : isDir ? "folder.fill" : "doc.fill")
                .foregroundStyle(waiting ? Theme.accent : isDir ? Color.blue : Color.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(place)
                    Text("·")
                    Text(sent, format: .relative(presentation: .named))
                    Text("·")
                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if let progress {
                    if let fraction = progress {
                        ProgressView(value: fraction).controlSize(.small)
                    } else {
                        ProgressView().progressViewStyle(.linear).controlSize(.small)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
