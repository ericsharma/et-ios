import CryptoKit
import Foundation

/// A delivery's pictures on the review page (Board #449): what each says
/// under it, which go side by side, and the device's copy of each. etd keeps
/// them on the Board's machine by their SHA-256; op `shot` has the bytes.
public enum ReviewShots {
    /// The lines under a picture.
    public struct Label: Equatable, Sendable {
        /// The agent's words (the device, light or dark), else the file's name.
        public var caption: String
        /// "Made on 3f6c2a9", "Made on 0a1b2c3, not the delivered 3f6c2a9",
        /// or that it is not known.
        public var commit: String
        /// Made on another commit than the delivered one, or on one not known.
        public var otherCommit: Bool
    }

    /// `commit`: the one checked out when it was made (empty: not known);
    /// `delivered`: the delivery's commit (empty: it named none).
    public static func label(name: String, caption: String, commit: String, delivered: String) -> Label {
        let caption = caption.isEmpty ? name : caption
        if commit.isEmpty {
            return Label(caption: caption, commit: "The commit it was made on is not known", otherCommit: !delivered.isEmpty)
        }
        if delivered.isEmpty || commit == delivered {
            return Label(caption: caption, commit: "Made on \(short(commit))", otherCommit: false)
        }
        return Label(caption: caption, commit: "Made on \(short(commit)), not the delivered \(short(delivered))", otherCommit: true)
    }

    /// The pictures in rows, by index: a "before" beside its "after" (the
    /// same name with "after" for "before"), or the two of a delivery that
    /// has only two; each other one alone.
    public static func rows(_ names: [String]) -> [[Int]] {
        let lower = names.map { $0.lowercased() }
        var paired: [Int: Int] = [:]
        for (i, name) in lower.enumerated() where name.contains("before") {
            let after = name.replacingOccurrences(of: "before", with: "after")
            if let j = lower.indices.first(where: { lower[$0] == after && paired[$0] == nil && $0 != i }), paired[i] == nil {
                paired[i] = j
                paired[j] = i
            }
        }
        if paired.isEmpty, names.count == 2 { return [[0, 1]] }
        var rows: [[Int]] = []
        var done = Set<Int>()
        for i in names.indices where !done.contains(i) {
            if let j = paired[i] {
                rows.append(lower[i].contains("before") ? [i, j] : [j, i])
                done.formUnion([i, j])
            } else {
                rows.append([i])
                done.insert(i)
            }
        }
        return rows
    }

    /// 64 lowercase hex digits: a hash the app may use as a file name.
    public static func hashOK(_ hash: String) -> Bool {
        hash.utf8.count == 64 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// `data`, if its SHA-256 is `hash`: a machine between cannot swap a picture.
    public static func verified(_ data: Data, hash: String) -> Data? {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return hashOK(hash) && digest == hash ? data : nil
    }

    private static func short(_ commit: String) -> String {
        String(commit.prefix(7))
    }
}

/// The device's copy of the review's pictures, by hash: a picture never
/// changes, so it is asked for once.
public struct ShotCache: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// In Caches: the system may clear it, and the Board has them for days.
    public static var standard: ShotCache {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return ShotCache(folder: caches.appendingPathComponent("review-shots", isDirectory: true))
    }

    private func file(_ hash: String) -> URL? {
        ReviewShots.hashOK(hash) ? folder.appendingPathComponent(hash) : nil
    }

    /// The bytes kept for `hash`, if they are still those of it.
    public func data(_ hash: String) -> Data? {
        guard let file = file(hash), let data = try? Data(contentsOf: file) else { return nil }
        return ReviewShots.verified(data, hash: hash)
    }

    /// Keeps `data` if it is that of `hash`; the bytes, or nil.
    @discardableResult public func keep(_ data: Data, hash: String) -> Data? {
        guard let data = ReviewShots.verified(data, hash: hash), let file = file(hash) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return data
    }
}
