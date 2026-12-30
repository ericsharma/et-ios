import Foundation

/// The file operations of `ShareOutbox`: the app's are FileManager's, a
/// test's can fail where it likes.
public protocol OutboxDisk: Sendable {
    /// With its parents.
    func createFolder(_ url: URL) throws
    func move(_ from: URL, to: URL) throws
    /// Whole or not at all.
    func write(_ data: Data, to url: URL) throws
    func read(_ url: URL) throws -> Data
    /// A folder that is not there has no contents; any other failure throws.
    func contents(of folder: URL) throws -> [URL]
    func remove(_ url: URL) throws
}

/// The share extension's outbox in the App Group (PLAN-files F7, plans/006):
/// files too large for the extension wait there for the app.
///
///   outbox/<id>/job.json     OutboxJob, with the names of its files
///   outbox/<id>/files/…      the files, as shared
///   outbox/<id>.partial/     a job being written
///
/// A job appears whole or not at all: its files move into `<id>.partial`,
/// `job.json` is written there, and the folder takes its name last. When a
/// step fails the files move back, so Try Again finds them where they were.
/// A job that can't be read or listed now is kept and shown, never deleted
/// for that.
public struct ShareOutbox<Disk: OutboxDisk>: Sendable {
    public let root: URL
    public let disk: Disk

    public init(root: URL, disk: Disk) {
        self.root = root
        self.disk = disk
    }

    static var partialSuffix: String { ".partial" }

    /// Moves `files` into a new job; the id of its folder.
    @discardableResult
    public func add(_ files: [URL], machine: String, session: String?,
                    now: Date = Date(), id: String = UUID().uuidString) throws -> String {
        let partial = root.appendingPathComponent(id + Self.partialSuffix)
        let folder = partial.appendingPathComponent("files")
        try disk.createFolder(folder)
        var moved: [(from: URL, to: URL)] = []
        do {
            for file in files {
                let target = folder.appendingPathComponent(file.lastPathComponent)
                try disk.move(file, to: target)
                moved.append((file, target))
            }
            let job = OutboxJob(machine: machine, session: session, created: now, items: files.map(\.lastPathComponent))
            try disk.write(try JSONEncoder().encode(job), to: partial.appendingPathComponent("job.json"))
            try disk.move(partial, to: root.appendingPathComponent(id))
            return id
        } catch {
            var restored = true
            for (from, to) in moved.reversed() {
                do { try disk.move(to, to: from) } catch { restored = false }
            }
            // A file that could not go back stays in the partial job, shown.
            if restored { try? disk.remove(partial) }
            throw error
        }
    }

    /// Every job, oldest first, then the ones without a date. Throws only
    /// when the outbox itself can't be listed: then nothing is known, and
    /// nothing may be deleted.
    public func entries() throws -> [OutboxEntry] {
        try disk.contents(of: root).map(entry).sorted { a, b in
            switch (a.job?.created, b.job?.created) {
            case let (x?, y?): x == y ? a.id < b.id : x < y
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): a.id < b.id
            }
        }
    }

    public func remove(_ entry: OutboxEntry) throws {
        try disk.remove(entry.folder)
    }

    private func entry(_ folder: URL) -> OutboxEntry {
        let name = folder.lastPathComponent
        let job = (try? disk.read(folder.appendingPathComponent("job.json")))
            .flatMap { try? JSONDecoder().decode(OutboxJob.self, from: $0) }
        guard !name.hasSuffix(Self.partialSuffix) else { return OutboxEntry(folder: folder, job: job, state: .partial) }
        guard let job else { return OutboxEntry(folder: folder, job: nil, state: .unreadable) }
        let listed: [URL]
        do {
            listed = try disk.contents(of: folder.appendingPathComponent("files"))
                .filter { $0.lastPathComponent != ".DS_Store" }
        } catch {
            return OutboxEntry(folder: folder, job: job, state: .unlisted)
        }
        let files: [URL]
        if let items = job.items {
            let names = Set(listed.map(\.lastPathComponent))
            let missing = items.filter { !names.contains($0) }
            guard missing.isEmpty else { return OutboxEntry(folder: folder, job: job, state: .incomplete(missing: missing)) }
            files = items.map { folder.appendingPathComponent("files").appendingPathComponent($0) }
        } else {
            files = listed.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        return OutboxEntry(folder: folder, job: job, state: files.isEmpty ? .empty : .ready(files))
    }
}

/// What a job is for.
public struct OutboxJob: Codable, Sendable, Equatable {
    public var machine: String
    public var session: String?
    public var created: Date
    /// The names under `files/`; nil in a job of an app before plans/006.
    public var items: [String]?

    public init(machine: String, session: String?, created: Date, items: [String]?) {
        self.machine = machine
        self.session = session
        self.created = created
        self.items = items
    }
}

/// One folder of the outbox.
public struct OutboxEntry: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable {
        /// To send, these files.
        case ready([URL])
        /// Nothing to send: delete it.
        case empty
        /// `job.json` can't be read now, or is of another app version.
        case unreadable
        /// Its files can't be listed now: try again later.
        case unlisted
        /// Files that `job.json` names are not there.
        case incomplete(missing: [String])
        /// Being written, or left by a share that failed.
        case partial
    }

    public let folder: URL
    public let job: OutboxJob?
    public let state: State

    public var id: String { folder.lastPathComponent }

    /// The names it holds, for a label.
    public var names: [String] {
        if case .ready(let files) = state { return files.map(\.lastPathComponent) }
        return job?.items ?? []
    }

    /// "photo.heic" or "3 files"; nil when the names aren't known.
    public var label: String? {
        switch names.count {
        case 0: nil
        case 1: names[0]
        default: "\(names.count) files"
        }
    }

    /// Why it is not sent; nil when it is ready (or empty).
    public var problem: String? {
        switch state {
        case .ready, .empty: nil
        case .unreadable: "Its details can't be read"
        case .unlisted: "Its files can't be read now"
        case .incomplete(let missing): "Missing: " + missing.joined(separator: ", ")
        case .partial: "Not finished: the share sheet may still be writing it"
        }
    }
}
