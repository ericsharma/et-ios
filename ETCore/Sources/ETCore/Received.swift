import Foundation

/// A file or folder that waits on a machine for this device: etd's `Inbox`
/// (since 0.0.53; etd docs/PROTOCOL.md, "Files for a device"). An agent
/// sends it with `etd send <path> <device>`; it waits 7 days, or until the
/// device says `done`.
public struct InboxEntry: Sendable, Hashable, Identifiable, Codable {
    /// Names it on its machine (hex): for `done`, and a push's `file`.
    public var hash: String
    /// The machine it waits on, by the network's name.
    public var machine: String
    public var name: String
    public var size: UInt64
    public var isDir: Bool
    public var sent: Date
    public var id: String { machine + ":" + hash }

    public init(hash: String, machine: String, name: String, size: UInt64, isDir: Bool, sent: Date) {
        self.hash = hash
        self.machine = machine
        self.name = name
        self.size = size
        self.isDir = isDir
        self.sent = sent
    }
}

/// A received file on this device: fetched from its machine, kept until the
/// owner deletes it (the machine forgets it once told `done`).
public struct ReceivedFile: Sendable, Hashable, Identifiable, Codable {
    public var entry: InboxEntry
    /// Relative to `ReceivedFolder.root`: the app's container moves.
    public var path: String
    public var fetched: Date
    /// Its machine was told `done`.
    public var done: Bool
    public var id: String { entry.id }
}

/// The received files (plans/006 Phase B), in a folder the app keeps:
///
///   <root>/<machine>/<hash16>/…      the file or folder, as etd fetched it
///   <root>/<machine>/<hash16>.json   its ReceivedFile
///
/// One record per file: a record that can't be read hides that file only.
public struct ReceivedFolder: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Where `fetchInbox` copies `entry` (it adds `<hash16>/<name>`). Throws
    /// for a machine name that would lead out of the folder.
    public func folder(for entry: InboxEntry) throws -> URL {
        guard AppRoute.isName(entry.machine), !entry.machine.hasPrefix("."), AppRoute.fileHash(entry.hash) == entry.hash else {
            throw ReceivedError.badItem(entry.name)
        }
        let folder = root.appendingPathComponent(entry.machine, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Records what `fetchInbox` returned for `entry`. Throws when it is not
    /// in the entry's own folder.
    @discardableResult
    public func keep(_ entry: InboxEntry, at path: String, now: Date = Date()) throws -> ReceivedFile {
        let base = try folder(for: entry).appendingPathComponent(Self.short(entry.hash)).standardizedFileURL.path + "/"
        let local = URL(fileURLWithPath: path).standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path + "/"
        guard local.hasPrefix(base), local.count > base.count else { throw ReceivedError.outside(entry.name) }
        let file = ReceivedFile(entry: entry, path: String(local.dropFirst(rootPath.count)), fetched: now, done: false)
        try write(file)
        return file
    }

    /// Its machine forgot it.
    public func markDone(_ file: ReceivedFile) throws {
        var file = file
        file.done = true
        try write(file)
    }

    public func url(of file: ReceivedFile) -> URL {
        root.appendingPathComponent(file.path)
    }

    /// Every kept file, newest sent first. A record whose file is gone, or
    /// that can't be read, is left out.
    public func files() -> [ReceivedFile] {
        let manager = FileManager.default
        let machines = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var files: [ReceivedFile] = []
        for machine in machines {
            let records = (try? manager.contentsOfDirectory(at: machine, includingPropertiesForKeys: nil)) ?? []
            for record in records where record.pathExtension == "json" {
                guard let data = try? Data(contentsOf: record),
                      let file = try? JSONDecoder().decode(ReceivedFile.self, from: data),
                      record.deletingPathExtension().lastPathComponent == Self.short(file.entry.hash),
                      manager.fileExists(atPath: url(of: file).path) else { continue }
                files.append(file)
            }
        }
        return files.sorted { $0.entry.sent == $1.entry.sent ? $0.id < $1.id : $0.entry.sent > $1.entry.sent }
    }

    /// The file and its record.
    public func remove(_ file: ReceivedFile) throws {
        let folder = try folder(for: file.entry)
        let short = Self.short(file.entry.hash)
        let content = folder.appendingPathComponent(short)
        if FileManager.default.fileExists(atPath: content.path) { try FileManager.default.removeItem(at: content) }
        try FileManager.default.removeItem(at: folder.appendingPathComponent(short + ".json"))
    }

    private func write(_ file: ReceivedFile) throws {
        let record = try folder(for: file.entry).appendingPathComponent(Self.short(file.entry.hash) + ".json")
        try JSONEncoder().encode(file).write(to: record, options: .atomic)
    }

    /// etd's folder name for a fetched collection.
    static func short(_ hash: String) -> String { String(hash.prefix(16)) }
}

public enum ReceivedError: Error, Equatable, CustomStringConvertible {
    case badItem(String)
    case outside(String)

    public var description: String {
        switch self {
        case .badItem(let name): "\(name) has a machine name or hash that E.T. can't keep"
        case .outside(let name): "\(name) landed outside E.T.'s Received folder"
        }
    }
}

/// What Files shows of the machines' inboxes.
public enum Inbox {
    /// `lists`: what each machine that answered listed, by the name it was
    /// asked by (an etd before 0.0.53 answers an error, so it is not in
    /// `lists`). Each entry is on the machine that listed it.
    ///
    /// `waiting`: what is not on this device yet, newest first. `tell`: kept
    /// files that their machine still lists or was never told `done` of, so
    /// it is told (again): `done` answers alike when nothing is there.
    public static func sort(_ lists: [String: [InboxEntry]], kept: [ReceivedFile]) -> (waiting: [InboxEntry], tell: [ReceivedFile]) {
        let keptIDs = Set(kept.map(\.id))
        var seen = Set<String>()
        var waiting: [InboxEntry] = []
        var listed = Set<String>()
        for (machine, list) in lists {
            for var entry in list {
                entry.machine = machine
                listed.insert(entry.id)
                if !keptIDs.contains(entry.id), seen.insert(entry.id).inserted { waiting.append(entry) }
            }
        }
        waiting.sort { $0.sent == $1.sent ? $0.id < $1.id : $0.sent > $1.sent }
        let tell = kept.filter { lists[$0.entry.machine] != nil && (!$0.done || listed.contains($0.id)) }
        return (waiting, tell)
    }
}
