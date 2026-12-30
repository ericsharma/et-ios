import Foundation

/// Keys in the order they came, at most `limit`: the oldest go first
/// (plans/009). The Logbook's applied targets were a Set cut with
/// `suffix(500)`, which drops any 500, so an old target could be written
/// again.
public struct OrderedCap: Equatable, Sendable {
    public private(set) var items: [String]
    public let limit: Int

    public init(_ items: [String], limit: Int) {
        self.limit = limit
        var seen = Set<String>()
        // A key twice: its last place counts.
        let unique = items.reversed().filter { seen.insert($0).inserted }.reversed()
        self.items = Array(unique.suffix(limit))
    }

    public func contains(_ key: String) -> Bool {
        items.contains(key)
    }

    /// `key` as the newest.
    public mutating func insert(_ key: String) {
        items.removeAll { $0 == key }
        items.append(key)
        if items.count > limit { items.removeFirst(items.count - limit) }
    }

    public mutating func formUnion(_ keys: some Sequence<String>) {
        for key in keys { insert(key) }
    }
}

/// The Logbook's lists kept from the archive by cursors (plans/009): a
/// list asked from 0 is complete and replaces what was there; one asked
/// from a later cursor has only what changed. etd's retention deletes
/// transcripts, and a cursor's answer names no deletion, so the app asks
/// from 0 every `fullEvery` reloads and after a switch of archive.
public enum LogbookSync {
    public static let fullEvery = 60

    public static func merged<Value>(_ old: [String: Value], _ new: [String: Value], since: UInt64) -> [String: Value] {
        since == 0 ? new : old.merging(new) { _, newer in newer }
    }

    /// The `reload`-th reload (from 1) asks from 0.
    public static func isFull(reload: Int) -> Bool {
        reload % fullEvery == 0
    }
}
