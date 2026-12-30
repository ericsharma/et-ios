import ETCore
import Foundation
import Observation
import UniformTypeIdentifiers

/// The share extension's state: the shared files (copied to our temporary
/// folder) or the shared links and text, the machine and session picked,
/// and the send.
///
/// Up to `ShareStore.extensionLimit` the extension sends itself; above it
/// the files go to the App Group outbox and the app sends them when it is
/// next opened (iOS may stop an extension during a long send).
///
/// Links and text (plans/006) are typed at a session's prompt without
/// Enter, a draft the owner finishes there, or become a Board task.
@MainActor @Observable
final class ShareModel {
    enum Phase: Equatable {
        case loading
        case picking
        case sending
        /// Cancel waits for the send to stop before deleting its files.
        case cancelling
        /// Where the files are; `typed`: the session has their paths.
        case sent(String, typed: Bool)
        /// The text is at the prompt, or the task is on the Board.
        case delivered(String)
        case queued
        case failed(String)
    }

    /// Where shared text goes.
    enum TextTarget: Hashable {
        case agent, board
    }

    private(set) var phase: Phase = .loading
    private(set) var files: [URL] = []
    private(set) var totalBytes: Int64 = 0
    private(set) var skipped = 0
    /// The shared links and text, editable before it goes; used only when
    /// no file was shared.
    var text = ""
    /// The Board task's title, from the text's first line.
    var title = ""
    var textTarget: TextTarget = .agent
    let machines: [ShareStore.Machine]
    /// The agents in the order of E.T.'s Home when it was last open; never
    /// a managed session (no terminal to type at).
    let agents: [ShareStore.Agent]
    var machine: ShareStore.Machine? {
        didSet {
            if machine != oldValue {
                session = nil
                connect()
            }
        }
    }
    /// nil: no session, only ~/etd-downloads.
    var session: String?
    /// Sessions as the machine reports them now (the cache until then).
    private(set) var sessions: [ShareStore.Session] = []
    private(set) var connecting = false
    private(set) var connectError: String?
    /// The agent that was picked, but has ended.
    private(set) var gone: String?
    private(set) var fraction: Double?

    @ObservationIgnored private var link = ReusedConnection<IrohHost>()
    /// `sessions` is the machine's answer, not the cache.
    @ObservationIgnored private var listed = false
    /// Each listed session's terminal size: text is typed at it, so the
    /// session does not resize.
    @ObservationIgnored private var sizes: [String: (cols: Int, rows: Int)] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let finish: () -> Void

    init(finish: @escaping () -> Void) {
        self.finish = finish
        let machines = ShareStore.loadMachines()
        self.machines = machines
        agents = ShareStore.loadAgents().filter { agent in
            !Live.isManaged(agent.session) && machines.contains { $0.name == agent.machine }
        }
    }

    var label: String { files.count == 1 ? files[0].lastPathComponent : "\(files.count) files" }
    var isLarge: Bool { totalBytes > ShareStore.extensionLimit }
    /// Links or text were shared, and no file.
    private(set) var isText = false
    /// The Board's machine, for a new task.
    var boardMachine: ShareStore.Machine? { machines.first(where: \.board) }

    /// What the Send button does now, and whether it can.
    var canSend: Bool {
        guard isText else { return machine != nil && !files.isEmpty }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch textTarget {
        case .agent: return machine != nil && session != nil && !body.isEmpty
        case .board: return boardMachine != nil && !title.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    // MARK: - The shared items

    func load(_ providers: [NSItemProvider]) async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var taken = Set<String>()
        var urls: [URL] = []
        var texts: [String] = []
        for provider in providers {
            switch Self.kind(of: provider) {
            case .link:
                if let url = await Self.loadLink(provider) { urls.append(url) } else { skipped += 1 }
                continue
            case .text:
                if let text = await Self.loadText(provider) { texts.append(text) } else { skipped += 1 }
                continue
            case .file:
                break
            }
            guard let copy = await Self.copy(provider, into: folder, taken: taken) else {
                skipped += 1
                continue
            }
            taken.insert(copy.lastPathComponent)
            files.append(copy)
            totalBytes += Self.size(copy)
        }
        if files.isEmpty, let payload = SharePayload.format(urls: urls, text: texts.isEmpty ? nil : texts.joined(separator: "\n\n")) {
            text = payload
            title = SharePayload.title(of: payload)
            isText = true

        } else {
            // Files go as files; a caption or link beside them is not sent.
            skipped += urls.count + texts.count
        }
        phase = .picking
        if machines.count == 1 { machine = machines[0] }
    }

    private enum Kind { case file, link, text }

    /// A file URL is a file; a web link is a link; an item that is only
    /// text is text; anything else is a file (photos, PDFs…).
    nonisolated private static func kind(of provider: NSItemProvider) -> Kind {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { return .file }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) { return .link }
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        if !types.isEmpty, types.allSatisfy({ $0.conforms(to: .text) }), provider.canLoadObject(ofClass: String.self) {
            return .text
        }
        return .file
    }

    private static func loadLink(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    private static func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in continuation.resume(returning: text) }
        }
    }

    /// The item as a file in `folder`: a file URL (Files) or a file
    /// representation (Photos and most apps).
    private static func copy(_ provider: NSItemProvider, into folder: URL, taken: Set<String>) async -> URL? {
        let fileURL = UTType.fileURL.identifier
        let type = provider.hasItemConformingToTypeIdentifier(fileURL) ? fileURL
            : provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .data) == true }
        guard let type else { return nil }
        return await withCheckedContinuation { continuation in
            let place: @Sendable (URL?) -> Void = { source in
                guard let source else { return continuation.resume(returning: nil) }
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let target = folder.appendingPathComponent(freeName(source.lastPathComponent, taken: taken))
                continuation.resume(returning: (try? FileManager.default.copyItem(at: source, to: target)) != nil ? target : nil)
            }
            if type == fileURL {
                _ = provider.loadItem(forTypeIdentifier: fileURL) { item, _ in
                    place((item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
                }
            } else {
                // The URL is valid only inside the handler: copy there.
                _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in place(url) }
            }
        }
    }

    /// A file's size, or the sum of every file in a folder or package.
    nonisolated private static func size(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        var total: Int64 = 0
        for case let file as URL in FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) ?? .init() {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    nonisolated private static func freeName(_ name: String, taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let ext = (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var n = 2
        while taken.contains(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)") { n += 1 }
        return ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
    }

    // MARK: - Machine and session

    /// The agent that the session is, if E.T. ranked it.
    var agent: ShareStore.Agent? {
        agents.first { $0.machine == machine?.name && $0.session == session }
    }

    func pick(_ agent: ShareStore.Agent) {
        machine = machines.first { $0.name == agent.machine }
        session = agent.session
        gone = nil
        if listed { dropEnded() }
    }

    /// The list of agents can be old: one that ended is not sent to.
    private func dropEnded() {
        guard phase == .picking, let session, !sessions.contains(where: { $0.name == session }) else { return }
        let title = agent?.title ?? session
        machine = nil
        gone = title
    }

    /// Connects to the picked machine and lists its sessions now.
    private func connect() {
        listed = false
        gone = nil
        guard let machine else { return }
        sessions = machine.sessions.filter { !Live.isManaged($0.name) }
        connectError = nil
        guard !isLarge else { return } // the app sends; no connection needed
        connecting = true
        Task {
            defer { if self.machine == machine { connecting = false } }
            do {
                let host = try await IrohLink.shared.connect(endpointId: machine.endpointId, relayURL: machine.relayURL)
                guard self.machine == machine else { return await host.close() }
                link.keep(host, for: machine.name)
                let live = try await host.mmList(machine: nil)
                guard self.machine == machine else { return }
                sessions = live.filter { !Live.isManaged($0.name) }.map { ShareStore.Session(name: $0.name, title: $0.title) }
                sizes = Dictionary(live.map { ($0.name, (cols: $0.cols, rows: $0.rows)) }, uniquingKeysWith: { a, _ in a })
                listed = true
                dropEnded()
            } catch {
                guard self.machine == machine else { return }
                connectError = ShareFailure.text(error, machine: machine.name)
            }
        }
    }

    // MARK: - Send

    func send() {
        if isText { return sendText() }
        guard let machine, !files.isEmpty else { return }
        if isLarge {
            do {
                try ShareStore.addJob(files, machine: machine.name, session: session)
                phase = .queued
            } catch {
                phase = .failed("Couldn't hand the files to E.T.: \(error.localizedDescription)")
            }
            return
        }
        phase = .sending
        fraction = nil
        let session = session
        let paths = files.map(\.path)
        task = Task {
            var used: IrohHost?
            do {
                let host = try await host(for: machine)
                used = host
                let sent = try await host.sendFiles(paths, session: session) { done, total in
                    guard total > 0 else { return }
                    let fraction = Double(done) / Double(total)
                    Task { @MainActor in self.fraction = fraction }
                }
                guard !Task.isCancelled else { return }
                phase = .sent(sent.paths.joined(separator: "\n"), typed: sent.typed)
                try? await Task.sleep(for: .seconds(1.5))
                close()
            } catch {
                await failed(error, on: used, machine: machine)
            }
        }
    }

    /// The text at the session's prompt (a bracketed paste, no Enter), or a
    /// new Board task. A failure says so; nothing is tried again by itself.
    private func sendText() {
        let target = textTarget
        guard let machine = target == .board ? boardMachine : machine else { return }
        let session = session
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        phase = .sending
        fraction = nil
        task = Task {
            var used: IrohHost?
            do {
                let host = try await host(for: machine)
                used = host
                let done: String
                switch target {
                case .agent:
                    guard let session else { return }
                    try await type(body, into: session, on: host)
                    done = "At the prompt of “\(agent?.title ?? session)”, ready for you to finish and send."
                case .board:
                    let reply = try await host.board(.add(title: title, body: body == title ? "" : body, forWho: "anyone"))
                    done = reply.task.map { "Task #\($0.id) is on the Board." } ?? "The task is on the Board."
                }
                guard !Task.isCancelled else { return }
                phase = .delivered(done)
                try? await Task.sleep(for: .seconds(1.5))
                close()
            } catch {
                await failed(error, on: used, machine: machine)
            }
        }
    }

    /// Attaches at the session's own size (nothing resizes), pastes, detaches.
    private func type(_ text: String, into session: String, on host: IrohHost) async throws {
        if sizes[session] == nil {
            let live = try await host.mmList(machine: nil)
            sizes = Dictionary(live.map { ($0.name, (cols: $0.cols, rows: $0.rows)) }, uniquingKeysWith: { a, _ in a })
        }
        guard let size = sizes[session] else { throw HostError.other("\(session) does not run any more.") }
        let attachment = try await host.mmAttach(machine: nil, name: session, cols: size.cols, rows: size.rows,
                                                 history: 0, readOnly: false)
        do {
            try await attachment.write(BracketedPaste.wrap(text))
        } catch {
            await attachment.detach()
            throw error
        }
        await attachment.detach()
    }

    private func host(for machine: ShareStore.Machine) async throws -> IrohHost {
        if let current = link.reuse(for: machine.name) { return current }
        let host = try await IrohLink.shared.connect(endpointId: machine.endpointId, relayURL: machine.relayURL)
        link.keep(host, for: machine.name)
        return host
    }

    private func failed(_ error: any Error, on used: IrohHost?, machine: ShareStore.Machine) async {
        // Try Again connects anew: this connection may be closed.
        if let used {
            link.failed(used)
            await used.close()
        }
        guard !Task.isCancelled else { return }
        phase = .failed(ShareFailure.text(error, machine: machine.name))
    }

    /// Stops a send, waits until it has stopped (it may still read the
    /// files), then deletes the copies and closes the sheet.
    func close() {
        guard phase != .cancelling else { return }
        let task = task
        let host = link.host
        if case .sending = phase { phase = .cancelling }
        task?.cancel()
        Task {
            await host?.close()
            await task?.value
            for file in files { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            finish()
        }
    }
}
