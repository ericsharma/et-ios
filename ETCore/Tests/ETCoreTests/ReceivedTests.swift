import Foundation
import Testing
@testable import ETCore

@Suite struct ReceivedTests {
    private let hashA = String(repeating: "a", count: 64)
    private let hashB = String(repeating: "b", count: 64)

    private func entry(_ hash: String, on machine: String = "trigkey", sent: TimeInterval = 100, name: String = "report.pdf") -> InboxEntry {
        InboxEntry(hash: hash, machine: machine, name: name, size: 5, isDir: false, sent: Date(timeIntervalSince1970: sent))
    }

    private func temporaryFolder() throws -> ReceivedFolder {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("received-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ReceivedFolder(root: root)
    }

    /// What etd's `fetchInbox` does: `<into>/<hash16>/<name>`.
    private func fetch(_ entry: InboxEntry, into folder: URL) throws -> String {
        let dir = folder.appendingPathComponent(String(entry.hash.prefix(16)))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(entry.name)
        try Data("hello".utf8).write(to: file)
        return file.path
    }

    @Test func aFetchedFileIsKeptUntilItIsRemoved() throws {
        let received = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: received.root) }
        let item = entry(hashA)
        let path = try fetch(item, into: try received.folder(for: item))
        let kept = try received.keep(item, at: path, now: Date(timeIntervalSince1970: 200))
        #expect(kept.path == "trigkey/aaaaaaaaaaaaaaaa/report.pdf")
        #expect(!kept.done)
        #expect(received.files() == [kept])
        #expect(try String(contentsOf: received.url(of: kept), encoding: .utf8) == "hello")

        try received.markDone(kept)
        #expect(received.files().map(\.done) == [true])

        // The app's container moves: a folder at another place reads the same.
        let moved = FileManager.default.temporaryDirectory.appendingPathComponent("received-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: received.root, to: moved)
        let again = ReceivedFolder(root: moved)
        defer { try? FileManager.default.removeItem(at: moved) }
        #expect(again.files().map(\.id) == [kept.id])
        #expect(FileManager.default.fileExists(atPath: again.url(of: kept).path))

        try again.remove(again.files()[0])
        #expect(again.files().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.appendingPathComponent("trigkey").path).isEmpty)
    }

    @Test func newestSentFirstAndAGoneFileIsLeftOut() throws {
        let received = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: received.root) }
        let old = entry(hashA, sent: 10), new = entry(hashB, on: "mac-mini", sent: 20)
        let keptOld = try received.keep(old, at: try fetch(old, into: try received.folder(for: old)))
        let keptNew = try received.keep(new, at: try fetch(new, into: try received.folder(for: new)))
        #expect(received.files().map(\.id) == [keptNew.id, keptOld.id])

        try FileManager.default.removeItem(at: received.url(of: keptNew))
        #expect(received.files().map(\.id) == [keptOld.id])
    }

    @Test func aRecordThatCannotBeReadHidesOnlyItsFile() throws {
        let received = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: received.root) }
        let a = entry(hashA), b = entry(hashB)
        try received.keep(a, at: try fetch(a, into: try received.folder(for: a)))
        try received.keep(b, at: try fetch(b, into: try received.folder(for: b)))
        try Data("{".utf8).write(to: received.root.appendingPathComponent("trigkey/bbbbbbbbbbbbbbbb.json"))
        #expect(received.files().map(\.entry.hash) == [hashA])
    }

    @Test func noPlaceOutsideTheFolder() throws {
        let received = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: received.root) }
        for machine in ["..", ".", "", "a/b", ".et-parts"] {
            #expect(throws: ReceivedError.self) { try received.folder(for: entry(hashA, on: machine)) }
        }
        #expect(throws: ReceivedError.self) { try received.folder(for: entry("../" + String(hashA.dropFirst(3)))) }
        #expect(throws: ReceivedError.self) { try received.folder(for: entry(hashA.uppercased())) }

        let item = entry(hashA)
        let folder = try received.folder(for: item)
        for path in [folder.path, folder.appendingPathComponent("aaaaaaaaaaaaaaaa").path,
                     folder.appendingPathComponent("aaaaaaaaaaaaaaaa/../../x").path,
                     folder.appendingPathComponent("bbbbbbbbbbbbbbbb/report.pdf").path, "/etc/passwd"] {
            #expect(throws: ReceivedError.outside("report.pdf")) { try received.keep(item, at: path) }
        }
        #expect(received.files().isEmpty)
    }

    // MARK: - Inbox

    @Test func waitingIsWhatIsNotHereNewestFirst() {
        let lists = ["trigkey": [entry(hashA, sent: 10)], "mac-mini": [entry(hashB, on: "mac-mini", sent: 30), entry(hashA, on: "mac-mini", sent: 20)]]
        let sorted = Inbox.sort(lists, kept: [])
        #expect(sorted.waiting.map(\.id) == ["mac-mini:" + hashB, "mac-mini:" + hashA, "trigkey:" + hashA])
        #expect(sorted.tell.isEmpty)
    }

    @Test func anEntryIsOnTheMachineThatListedIt() {
        let sorted = Inbox.sort(["trigkey": [entry(hashA, on: "Trigkey.local")]], kept: [])
        #expect(sorted.waiting.map(\.machine) == ["trigkey"])
    }

    @Test func aKeptFileIsNotWaitingAndItsMachineIsToldAgain() {
        let listed = entry(hashA, sent: 10)
        let kept = ReceivedFile(entry: listed, path: "trigkey/aaaaaaaaaaaaaaaa/report.pdf", fetched: Date(), done: true)
        let sorted = Inbox.sort(["trigkey": [listed, entry(hashB)]], kept: [kept])
        #expect(sorted.waiting.map(\.hash) == [hashB])
        #expect(sorted.tell == [kept])
    }

    @Test func doneIsToldWhenItsMachineAnswers() {
        let notTold = ReceivedFile(entry: entry(hashA), path: "trigkey/aaaaaaaaaaaaaaaa/report.pdf", fetched: Date(), done: false)
        let told = ReceivedFile(entry: entry(hashB), path: "trigkey/bbbbbbbbbbbbbbbb/report.pdf", fetched: Date(), done: true)
        let elsewhere = ReceivedFile(entry: entry(hashB, on: "mac-mini"), path: "mac-mini/bbbbbbbbbbbbbbbb/report.pdf", fetched: Date(), done: false)
        // trigkey answered an empty list; mac-mini did not answer (or is an older etd).
        let sorted = Inbox.sort(["trigkey": []], kept: [notTold, told, elsewhere])
        #expect(sorted.tell == [notTold])
        #expect(sorted.waiting.isEmpty)
    }
}
