import Foundation

/// When the owner last had each session (`<machine>/<session>`) on the
/// screen: here, and through the Board on every device (etd Board #416).
/// The newest time counts.
public struct OpenedTimes: Sendable {
    /// The most sessions in one request to the Board.
    public static let most = 100

    public private(set) var times: [String: Date]
    /// What the Board has; nil: not known, or an etd before 0.0.52.
    private var board: [String: UInt64]?
    /// What the Board was told, also if it kept another time (its clock is
    /// behind this one's).
    private var told: [String: UInt64] = [:]

    public init(_ times: [String: Date] = [:]) { self.times = times }

    public subscript(id: String) -> Date? { times[id] }

    public mutating func mark(_ id: String, now: Date = .now) {
        times[id] = now
        // Old ones go: a day later the session is quiet anyway.
        times = times.filter { now.timeIntervalSince($0.value) < 14 * 86400 }
    }

    /// The Board's times, from its overview.
    public mutating func take(_ board: [String: UInt64]?) {
        self.board = board
        for (id, at) in board ?? [:] {
            let at = Date(timeIntervalSince1970: Double(at))
            if times[id].map({ $0 < at }) ?? true { times[id] = at }
        }
    }

    /// What the Board does not have yet, the newest first if there are many.
    public func due(now: Date = .now) -> [String: UInt64] {
        guard let board else { return [:] }
        let news = times.compactMap { id, at -> (String, UInt64)? in
            guard now.timeIntervalSince(at) < AgentRank.quietAfter, at.timeIntervalSince1970 > 0 else { return nil }
            let at = UInt64(at.timeIntervalSince1970)
            return at > max(board[id] ?? 0, told[id] ?? 0) ? (id, at) : nil
        }
        return Dictionary(uniqueKeysWithValues: news.sorted { $0.1 > $1.1 }.prefix(Self.most))
    }

    /// The Board answered.
    public mutating func sent(_ due: [String: UInt64]) { told.merge(due) { max($0, $1) } }
}
