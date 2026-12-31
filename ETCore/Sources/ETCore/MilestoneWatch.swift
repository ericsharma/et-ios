import Foundation

/// Watch for this (Board #353): from a terminal's selection, literal text to
/// wait for in that session's future output ("Listening on"), once or for a
/// while. The session's machine watches (etd's op `watch`, an etd after
/// 0.0.53) and sends the one push; the app lists the watches on Home and
/// says a match it sees while it is open, once.
public enum MilestoneWatch {
    /// The longest text etd takes.
    public static let longest = 200

    /// The text to wait for, from a selection: its first line with words, its
    /// spaces as one, cut at a word to `longest`. Nil: nothing to wait for.
    public static func text(fromSelection selection: String) -> String? {
        let line = selection.split(whereSeparator: \.isNewline).lazy
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .first { !$0.isEmpty }
        guard let line else { return nil }
        var text = String(String.UnicodeScalarView(line.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        if text.count > longest {
            let cut = String(text.prefix(longest))
            text = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut
        }
        return text.isEmpty ? nil : text
    }

    /// How long it waits.
    public enum Wait: String, CaseIterable, Identifiable, Sendable {
        /// Until the text appears, or the session ends.
        case once
        case quarterHour, hour, fourHours

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .once: "Until it appears"
            case .quarterHour: "For 15 minutes"
            case .hour: "For 1 hour"
            case .fourHours: "For 4 hours"
            }
        }

        /// When it ends by itself (Unix seconds); nil: never.
        public func until(now: Date = .now) -> UInt64? {
            let seconds: Double? = switch self {
            case .once: nil
            case .quarterHour: 15 * 60
            case .hour: 3600
            case .fourHours: 4 * 3600
            }
            return seconds.map { UInt64(now.timeIntervalSince1970 + $0) }
        }
    }

    /// How a watch stands, in etd's words; another word is a newer etd's.
    public enum State: Equatable, Sendable {
        case watching, matched, ended, expired, cancelled, failed
        case unknown(String)

        public init(_ word: String) {
            self = switch word {
            case "watching": .watching
            case "matched": .matched
            case "ended": .ended
            case "expired": .expired
            case "cancelled": .cancelled
            case "failed": .failed
            default: .unknown(word)
            }
        }
    }

    /// One watch of one machine.
    public struct Entry: Identifiable, Equatable, Sendable {
        public var machine: String
        public var number: UInt64
        public var session: String
        public var text: String
        public var created: UInt64
        public var until: UInt64?
        public var state: State
        /// When it left `watching`.
        public var at: UInt64?
        /// The line it matched, or why it ended.
        public var why: String

        public init(machine: String, number: UInt64, session: String, text: String, created: UInt64, until: UInt64?, state: State,
                    at: UInt64?, why: String) {
            (self.machine, self.number, self.session, self.text, self.created, self.until, self.state, self.at, self.why) =
                (machine, number, session, text, created, until, state, at, why)
        }

        /// The same on every refresh, also after etd started again and
        /// numbers its watches from 1 anew.
        public var id: String { "\(machine)/\(number)/\(created)" }
    }

    /// What Home shows: those that watch, then those that matched in the last
    /// hour, the newest first; ended, expired and cancelled ones not.
    public static func shown(_ entries: [Entry], now: Date = .now) -> [Entry] {
        let hour = UInt64(max(0, now.timeIntervalSince1970 - 3600))
        let watching = entries.filter { $0.state == .watching }.sorted { $0.created > $1.created }
        let matched = entries.filter { $0.state == .matched && ($0.at ?? 0) >= hour }.sorted { ($0.at ?? 0) > ($1.at ?? 0) }
        return watching + matched
    }

    /// Matches this device has said: each once, also across reconnects and
    /// launches.
    public struct Announced: Equatable, Sendable {
        public private(set) var ids: Set<String>

        public init(_ ids: Set<String> = []) { self.ids = ids }

        /// The matches of every machine not said yet; from now on they are.
        /// A machine's first look (`quiet`) says none: what matched before
        /// this device looked was pushed.
        public mutating func take(_ entries: [Entry], quiet: Set<String> = []) -> [Entry] {
            let matched = entries.filter { $0.state == .matched }
            let new = matched.filter { !ids.contains($0.id) && !quiet.contains($0.machine) }
            ids = Set(matched.map(\.id)).union(ids.filter { id in entries.contains { $0.id == id } })
            return new
        }
    }
}
