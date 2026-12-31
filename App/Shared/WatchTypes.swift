import Foundation

// Watch for this (Board #353): etd's `watch` JSON (et-proto `watch.rs`) as
// the app's types. AppTypesTests read etd's own examples with them, so this
// file imports only Foundation.

/// One watch of a session's output, on its machine.
struct TerminalWatch: Decodable, Identifiable, Hashable, Sendable {
    var id: UInt64
    var session: String
    var started: UInt64
    var text: String
    var created: UInt64
    var until: UInt64?
    /// "watching", "matched", "ended", "expired", "cancelled", "failed";
    /// another word is a newer etd's.
    var state: String
    var at: UInt64?
    /// The line it matched, or why it ended.
    var why: String

    enum CodingKeys: String, CodingKey { case id, session, started, text, created, until, state, at, why }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UInt64.self, forKey: .id)
        session = try c.decode(String.self, forKey: .session)
        started = try c.decodeIfPresent(UInt64.self, forKey: .started) ?? 0
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        created = try c.decodeIfPresent(UInt64.self, forKey: .created) ?? 0
        until = try c.decodeIfPresent(UInt64.self, forKey: .until)
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
        at = try c.decodeIfPresent(UInt64.self, forKey: .at)
        why = try c.decodeIfPresent(String.self, forKey: .why) ?? ""
    }
}

/// `watch::Reply`: `reply` says which field is set.
struct WatchReply: Decodable, Sendable {
    var reply: String
    var watch: TerminalWatch?
    var watches: [TerminalWatch]?
    var error: String?
}

/// The ops the app sends (`watch::Op`).
enum WatchOp: Sendable {
    /// `until`: Unix seconds; nil: until it appears or the session ends.
    case add(session: String, started: UInt64, text: String, until: UInt64?)
    case list
    case cancel(UInt64)

    var json: String {
        let op: [String: Any] = switch self {
        case .add(let session, let started, let text, let until):
            ["op": "add", "session": session, "started": started, "text": text].merging(until.map { ["until": $0] } ?? [:]) { $1 }
        case .list: ["op": "list"]
        case .cancel(let id): ["op": "cancel", "id": id]
        }
        let data = (try? JSONSerialization.data(withJSONObject: op)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
