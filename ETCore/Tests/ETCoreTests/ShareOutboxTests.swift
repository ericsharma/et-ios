import Foundation
import Testing
@testable import ETCore

@Suite struct ShareOutboxTests {
    private let root = URL(fileURLWithPath: "/group/outbox")
    private let temp = URL(fileURLWithPath: "/tmp/share-1")

    private func shared(_ disk: MemoryDisk, _ names: [String]) -> [URL] {
        names.map { name in
            let url = temp.appendingPathComponent(name)
            disk.put(url, Data(name.utf8))
            return url
        }
    }

    @Test func aJobAppearsWithItsFilesInOrder() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        let files = shared(disk, ["b.mov", "a.pdf"])
        let id = try outbox.add(files, machine: "trigkey", session: "claude", now: Date(timeIntervalSince1970: 10), id: "J")
        #expect(id == "J")
        let entries = try outbox.entries()
        #expect(entries.count == 1)
        #expect(entries[0].job == OutboxJob(machine: "trigkey", session: "claude", created: Date(timeIntervalSince1970: 10),
                                            items: ["b.mov", "a.pdf"]))
        #expect(entries[0].state == .ready([root.appendingPathComponent("J/files/b.mov"), root.appendingPathComponent("J/files/a.pdf")]))
        #expect(entries[0].label == "2 files")
        #expect(!disk.exists(files[0]))
    }

    @Test func aFailureAfterTheFirstFileLeavesEveryOriginalAndNoJob() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        let files = shared(disk, ["one.mov", "two.mov", "three.mov"])
        disk.fail = { op, url in op == "move" && url.lastPathComponent == "two.mov" && url.path.hasPrefix("/tmp") }
        #expect(throws: (any Error).self) { try outbox.add(files, machine: "m", session: nil, id: "J") }
        disk.fail = { _, _ in false }
        for file in files { #expect(disk.exists(file)) }
        #expect(try outbox.entries().isEmpty)
        // Try Again finds the files where they were.
        try outbox.add(files, machine: "m", session: nil, id: "K")
        #expect(try outbox.entries().map(\.id) == ["K"])
    }

    @Test func aFailureWritingTheJobLeavesEveryOriginal() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        let files = shared(disk, ["one.mov", "two.mov"])
        disk.fail = { op, url in op == "write" && url.lastPathComponent == "job.json" }
        #expect(throws: (any Error).self) { try outbox.add(files, machine: "m", session: nil, id: "J") }
        for file in files { #expect(disk.exists(file)) }
        #expect(try outbox.entries().isEmpty)
    }

    @Test func aFailurePublishingTheJobLeavesEveryOriginal() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        let files = shared(disk, ["one.mov"])
        disk.fail = { op, url in op == "move" && url.lastPathComponent == "J.partial" }
        #expect(throws: (any Error).self) { try outbox.add(files, machine: "m", session: nil, id: "J") }
        #expect(disk.exists(files[0]))
        #expect(try outbox.entries().isEmpty)
    }

    @Test func aFileThatCannotGoBackStaysInAPartialJobThatIsShown() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        let files = shared(disk, ["one.mov"])
        disk.fail = { op, url in op == "write" || (op == "move" && url.path.hasPrefix("/group")) }
        #expect(throws: (any Error).self) { try outbox.add(files, machine: "m", session: nil, id: "J") }
        disk.fail = { _, _ in false }
        let entries = try outbox.entries()
        #expect(entries.map(\.id) == ["J.partial"])
        #expect(entries[0].state == .partial)
        #expect(entries[0].problem != nil)
        #expect(disk.exists(root.appendingPathComponent("J.partial/files/one.mov")))
    }

    @Test func aTransientListingFailureKeepsTheJob() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        try outbox.add(shared(disk, ["one.mov"]), machine: "m", session: nil, id: "J")
        disk.fail = { op, url in op == "contents" && url.lastPathComponent == "files" }
        #expect(try outbox.entries().map(\.state) == [.unlisted])
        disk.fail = { _, _ in false }
        #expect(try outbox.entries().map(\.state) == [.ready([root.appendingPathComponent("J/files/one.mov")])])
    }

    @Test func anOutboxThatCannotBeListedThrows() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        try outbox.add(shared(disk, ["one.mov"]), machine: "m", session: nil, id: "J")
        disk.fail = { op, url in op == "contents" && url == root }
        #expect(throws: (any Error).self) { try outbox.entries() }
    }

    @Test func noOutboxIsNoJobs() throws {
        #expect(try ShareOutbox(root: root, disk: MemoryDisk()).entries().isEmpty)
    }

    @Test func anUnreadableJobIsKeptAndShown() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        disk.put(root.appendingPathComponent("J/job.json"), Data("{not json".utf8))
        disk.put(root.appendingPathComponent("J/files/one.mov"), Data())
        // Left by an app before plans/006: files, no job.json.
        disk.put(root.appendingPathComponent("K/files/two.mov"), Data())
        let entries = try outbox.entries()
        #expect(entries.map(\.id) == ["J", "K"])
        #expect(entries.map(\.state) == [.unreadable, .unreadable])
    }

    @Test func aMissingFileIsIncompleteNotSentInPart() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        try outbox.add(shared(disk, ["one.mov", "two.mov"]), machine: "m", session: nil, id: "J")
        try disk.remove(root.appendingPathComponent("J/files/two.mov"))
        let entry = try #require(try outbox.entries().first)
        #expect(entry.state == .incomplete(missing: ["two.mov"]))
        #expect(entry.problem == "Missing: two.mov")
    }

    @Test func aJobOfAnOlderAppSendsWhatItsFolderHolds() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        let old = #"{"machine":"m","created":5}"#
        disk.put(root.appendingPathComponent("J/job.json"), Data(old.utf8))
        disk.put(root.appendingPathComponent("J/files/b"), Data())
        disk.put(root.appendingPathComponent("J/files/a"), Data())
        disk.put(root.appendingPathComponent("E/job.json"), Data(old.utf8))
        let entries = try outbox.entries()
        #expect(entries.map(\.id) == ["E", "J"])
        #expect(entries[0].state == .empty)
        #expect(entries[1].state == .ready([root.appendingPathComponent("J/files/a"), root.appendingPathComponent("J/files/b")]))
        #expect(entries[1].job?.items == nil)
    }

    @Test func jobsGoOldestFirstThenUndated() throws {
        let disk = MemoryDisk()
        let outbox = ShareOutbox(root: root, disk: disk)
        try outbox.add(shared(disk, ["a"]), machine: "m", session: nil, now: Date(timeIntervalSince1970: 20), id: "A")
        try outbox.add(shared(disk, ["b"]), machine: "m", session: nil, now: Date(timeIntervalSince1970: 10), id: "B")
        disk.put(root.appendingPathComponent("0/files/c"), Data())
        #expect(try outbox.entries().map(\.id) == ["B", "A", "0"])
        try outbox.remove(try #require(try outbox.entries().first))
        #expect(try outbox.entries().map(\.id) == ["A", "0"])
    }
}

/// The outbox on the real file system, as the app's FileDisk (App/ShareKit)
/// does it: the partial folder's rename, a folder that is not there.
@Suite struct ShareOutboxOnDiskTests {
    struct Disk: OutboxDisk {
        func createFolder(_ url: URL) throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        func move(_ from: URL, to: URL) throws { try FileManager.default.moveItem(at: from, to: to) }
        func write(_ data: Data, to url: URL) throws { try data.write(to: url, options: .atomic) }
        func read(_ url: URL) throws -> Data { try Data(contentsOf: url) }
        func contents(of folder: URL) throws -> [URL] {
            do {
                return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            } catch CocoaError.fileReadNoSuchFile {
                return []
            }
        }
        func remove(_ url: URL) throws { try FileManager.default.removeItem(at: url) }
    }

    @Test func aJobGoesInWholeAndOut() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let outbox = ShareOutbox(root: base.appendingPathComponent("outbox"), disk: Disk())
        #expect(try outbox.entries().isEmpty)
        let temp = base.appendingPathComponent("share")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let file = temp.appendingPathComponent("clip.mov")
        try Data("x".utf8).write(to: file)
        try outbox.add([file], machine: "m", session: nil, id: "J")
        let entry = try #require(try outbox.entries().first)
        // A listing names /private/var where the root says /var: compare names.
        guard case .ready(let files) = entry.state else { Issue.record("not ready: \(entry.state)"); return }
        #expect(files.map(\.lastPathComponent) == ["clip.mov"])
        #expect(FileManager.default.fileExists(atPath: files[0].path))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(!FileManager.default.fileExists(atPath: outbox.root.appendingPathComponent("J.partial").path))
        try outbox.remove(entry)
        #expect(try outbox.entries().isEmpty)
    }
}

/// Files and folders in memory; `fail(op, url)` makes an operation throw.
final class MemoryDisk: OutboxDisk, @unchecked Sendable {
    private var files: [String: Data] = [:]
    private var folders: Set<String> = []
    private let lock = NSLock()
    var fail: (String, URL) -> Bool = { _, _ in false }

    struct Failed: Error {}

    func put(_ url: URL, _ data: Data) {
        lock.withLock {
            files[url.path] = data
            addParents(of: url.path)
        }
    }

    func exists(_ url: URL) -> Bool {
        lock.withLock { files[url.path] != nil || folders.contains(url.path) }
    }

    private func addParents(of path: String) {
        var parent = (path as NSString).deletingLastPathComponent
        while parent != "/" && !parent.isEmpty {
            folders.insert(parent)
            parent = (parent as NSString).deletingLastPathComponent
        }
    }

    private func check(_ op: String, _ url: URL) throws {
        if fail(op, url) { throw Failed() }
    }

    func createFolder(_ url: URL) throws {
        try check("createFolder", url)
        lock.withLock {
            folders.insert(url.path)
            addParents(of: url.path)
        }
    }

    func move(_ from: URL, to: URL) throws {
        try check("move", from)
        try lock.withLock {
            guard files[to.path] == nil, !folders.contains(to.path) else { throw Failed() }
            if let data = files.removeValue(forKey: from.path) {
                files[to.path] = data
            } else if folders.contains(from.path) {
                let prefix = from.path + "/"
                for (path, data) in files where path.hasPrefix(prefix) {
                    files.removeValue(forKey: path)
                    files[to.path + "/" + path.dropFirst(prefix.count)] = data
                }
                for path in folders where path == from.path || path.hasPrefix(prefix) {
                    folders.remove(path)
                    folders.insert(to.path + path.dropFirst(from.path.count))
                }
            } else {
                throw Failed()
            }
            addParents(of: to.path)
        }
    }

    func write(_ data: Data, to url: URL) throws {
        try check("write", url)
        lock.withLock {
            files[url.path] = data
            addParents(of: url.path)
        }
    }

    func read(_ url: URL) throws -> Data {
        try check("read", url)
        guard let data = lock.withLock({ files[url.path] }) else { throw Failed() }
        return data
    }

    func contents(of folder: URL) throws -> [URL] {
        try check("contents", folder)
        return lock.withLock {
            let prefix = folder.path + "/"
            let names = (Array(files.keys) + Array(folders)).filter { $0.hasPrefix(prefix) }
                .map { String($0.dropFirst(prefix.count).split(separator: "/")[0]) }
            return Set(names).sorted().map { folder.appendingPathComponent($0) }
        }
    }

    func remove(_ url: URL) throws {
        try check("remove", url)
        try lock.withLock {
            let prefix = url.path + "/"
            guard files[url.path] != nil || folders.contains(url.path) else { throw Failed() }
            files = files.filter { $0.key != url.path && !$0.key.hasPrefix(prefix) }
            folders = folders.filter { $0 != url.path && !$0.hasPrefix(prefix) }
        }
    }
}
