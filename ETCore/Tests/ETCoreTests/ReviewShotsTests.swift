import CryptoKit
import Foundation
import Testing
@testable import ETCore

@Suite struct ReviewShotsTests {
    let delivered = "3f6c2a9e8d1b4f7a0c5e2d9b8a7f6e5d4c3b2a19"

    @Test func aPictureSaysItsDeviceAndItsCommit() {
        let same = ReviewShots.label(name: "after.png", caption: "iPhone 17 Pro, dark", commit: delivered, delivered: delivered)
        #expect(same == .init(caption: "iPhone 17 Pro, dark", commit: "Made on 3f6c2a9", otherCommit: false))
        let older = ReviewShots.label(name: "before.png", caption: "", commit: "0a1b2c3d", delivered: delivered)
        #expect(older == .init(caption: "before.png", commit: "Made on 0a1b2c3, not the delivered 3f6c2a9", otherCommit: true))
        let unknown = ReviewShots.label(name: "a.png", caption: "Mac", commit: "", delivered: delivered)
        #expect(unknown.otherCommit && unknown.commit == "The commit it was made on is not known")
        // A delivery that names no commit: nothing to compare with.
        #expect(!ReviewShots.label(name: "a.png", caption: "", commit: "0a1b2c3d", delivered: "").otherCommit)
    }

    @Test func aBeforeGoesBesideItsAfter() {
        #expect(ReviewShots.rows(["after.png", "before.png"]) == [[1, 0]])
        #expect(ReviewShots.rows(["one.png", "two.png"]) == [[0, 1]], "two of them: side by side")
        #expect(ReviewShots.rows(["list-before.png", "detail.png", "list-after.png"]) == [[0, 2], [1]])
        #expect(ReviewShots.rows(["a.png", "b.png", "c.png"]) == [[0], [1], [2]])
        #expect(ReviewShots.rows(["before.png"]) == [[0]])
        #expect(ReviewShots.rows([]) == [])
    }

    @Test func onlyTheBytesOfTheHashAreKept() throws {
        let bytes = Data("a picture".utf8)
        let real = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let other = String(repeating: "b", count: 64)
        #expect(ReviewShots.verified(bytes, hash: real) == bytes)
        #expect(ReviewShots.verified(bytes, hash: other) == nil, "another picture")
        #expect(!ReviewShots.hashOK("../board.json") && !ReviewShots.hashOK(real.uppercased()))

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = ShotCache(folder: folder)
        #expect(cache.data(real) == nil)
        #expect(cache.keep(bytes, hash: other) == nil)
        #expect(cache.keep(bytes, hash: real) == bytes)
        #expect(cache.data(real) == bytes)
        // A file changed on the disk is not that picture any more.
        try Data("other".utf8).write(to: folder.appendingPathComponent(real))
        #expect(cache.data(real) == nil)
    }
}
