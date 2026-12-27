import ETCore
import Foundation

/// Stand-ins for etd's reader (EtLinkTurns in the app), which the tests of the
/// app's follower cannot link: Claude Code's lines with ETCore's own parser,
/// and a tree of entries as Pi writes them.
enum TestReaders {
    /// Claude Code's lines, and `tree`'s for the agent "tree".
    @MainActor static func make(_ key: LogbookKey, agent: String) -> (any TurnReader)? {
        switch agent {
        case "claude", "": ParsedTurns()
        case "tree": TreeTurns()
        default: nil
        }
    }
}

/// Where a chunk begins, and whether that goes on from the last one.
private func place(_ lines: [String], end: UInt64, next: UInt64?) -> (start: UInt64, goesOn: Bool) {
    let start = Transcript.start(of: lines, end: end)
    return (start, next.map { $0 == start } ?? true)
}

/// All lines read again with each chunk, as the app did before et-ios 010.
final class ParsedTurns: TurnReader, @unchecked Sendable {
    private var lines: [String] = []
    private var start: UInt64?
    private var next: UInt64 = 0
    private var shown: [Transcript.Turn] = []

    func read(offset: UInt64, lines new: [String], live: Bool) -> TurnChange {
        let (at, goesOn) = new.isEmpty ? (offset, true) : place(new, end: offset, next: start == nil ? nil : next)
        let reset = !goesOn && start != nil
        if reset { (lines, start) = ([], nil) }
        if !new.isEmpty, start == nil { start = at }
        lines += new
        next = offset
        let turns = Transcript.parse(lines: lines, leading: (start ?? 0) > 0)
        let first = zip(shown, turns).prefix { $0 == $1 }.count
        shown = turns
        return TurnChange(first: reset ? 0 : first, turns: Array(turns[first...]), reset: reset, live: live)
    }

    func select(leaf: String) -> TurnChange { TurnChange(first: shown.count, turns: []) }
    var startOffset: UInt64? { start }
    var nextOffset: UInt64 { next }
}

/// Entries `{"id","parent","prompt"?,"text"?}`: a turn per prompt, on the
/// branch of the selected entry. A new entry is selected, as Pi does. An
/// entry written again with other text replaces it (as Gemini CLI writes a
/// message again).
final class TreeTurns: TurnReader, @unchecked Sendable {
    private struct Entry: Decodable {
        let id: String
        let parent: String?
        let prompt: String?
        let text: String?
    }

    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var leaf: String?
    private var start: UInt64?
    private var next: UInt64 = 0
    private var shown: [Transcript.Turn] = []

    func read(offset: UInt64, lines: [String], live: Bool) -> TurnChange {
        if !lines.isEmpty, start == nil { start = place(lines, end: offset, next: nil).start }
        next = offset
        for line in lines {
            guard let entry = try? JSONDecoder().decode(Entry.self, from: Data(line.utf8)) else { continue }
            if entries[entry.id] == nil { order.append(entry.id) }
            entries[entry.id] = entry
            leaf = entry.id
        }
        return change(live: live)
    }

    func select(leaf: String) -> TurnChange {
        self.leaf = leaf
        return change(live: true)
    }

    private func change(live: Bool) -> TurnChange {
        var path: [Entry] = []
        var at = leaf
        while let id = at, let entry = entries[id], path.count <= entries.count {
            path.insert(entry, at: 0)
            at = entry.parent
        }
        var turns: [Transcript.Turn] = []
        for entry in path {
            if let prompt = entry.prompt { turns.append(Transcript.Turn(id: entry.id, prompt: prompt, reply: "")) }
            if let text = entry.text {
                if turns.isEmpty { turns.append(Transcript.Turn(id: Transcript.leadingTurnID, prompt: "", reply: "")) }
                turns[turns.count - 1].parts.append(.text(id: entry.id, text))
                turns[turns.count - 1].reply += (turns[turns.count - 1].reply.isEmpty ? "" : "\n\n") + text
                turns[turns.count - 1].ended = true
            }
        }
        let first = zip(shown, turns).prefix { $0 == $1 }.count
        shown = turns
        return TurnChange(first: first, turns: Array(turns[first...]), live: live)
    }

    var startOffset: UInt64? { start }
    var nextOffset: UInt64 { next }
}
