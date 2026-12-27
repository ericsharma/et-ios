import ETCore
import EtLink
import Foundation

/// etd's own reader of a transcript (et-link's `LogReader`, docs/TRANSCRIPTS.md
/// in Vendor/etd) behind ETCore's `TurnReader`: the Logbook, Read, Copilot
/// and Speaker read every agent's lines as etd reads its archive. Its turns go
/// over as ETCore's `SharedTurn`, so ETCore and its tests need no EtLink.
final class EtLinkTurns: TurnReader {
    private let reader: LogReader

    private init(_ reader: LogReader) { self.reader = reader }

    /// nil: this version cannot read that agent's lines (an agent from a
    /// newer etd). They are not read as Claude Code's.
    static func reader(_ key: LogbookKey, agent: String) -> (any TurnReader)? {
        logReader(key: LogKey(machine: key.machine, sessionId: key.sessionId), agent: agent).map(EtLinkTurns.init)
    }

    /// This app reads that agent's transcripts.
    static func reads(_ agent: String) -> Bool {
        logReader(key: LogKey(machine: "", sessionId: ""), agent: agent) != nil
    }

    func read(offset: UInt64, lines: [String], live: Bool) -> TurnChange {
        Self.change(reader.read(chunk: LogChunk(offset: offset, lines: lines, live: live)))
    }

    func select(leaf: String) -> TurnChange { Self.change(reader.select(leaf: leaf)) }

    var startOffset: UInt64? { reader.startOffset() }

    var nextOffset: UInt64 { reader.nextOffset() }

    private static func change(_ change: LogChange) -> TurnChange {
        TurnChange(first: Int(change.first), turns: change.turns.map { Transcript.Turn(SharedTurn($0)) },
                   reset: change.reset, live: change.live)
    }
}

extension SharedTurn {
    init(_ turn: LogTurn) {
        self.init(id: turn.id, parent: turn.parent, prompt: turn.prompt, note: turn.note, timeMs: turn.timeMs,
                  parts: turn.parts.map(SharedTurn.Part.init), ended: turn.ended, model: turn.model, context: turn.context)
    }
}

extension SharedTurn.Part {
    init(_ part: LogPart) {
        let content: SharedTurn.Content = switch part.content {
        case .text(let text): .text(text)
        case .tool(let name, let summary, let outcome, let output):
            .tool(name: name, summary: summary, outcome: outcome.map(SharedTurn.Outcome.init), output: output)
        case .interrupted: .interrupted
        case .compacted(let trigger): .compacted(trigger: trigger)
        case .gap: .gap
        }
        self.init(id: part.id, entry: part.entry, timeMs: part.timeMs, content: content)
    }
}

extension SharedTurn.Outcome {
    init(_ outcome: LogOutcome) {
        self = switch outcome {
        case .done: .done
        case .failed: .failed
        case .denied: .denied
        }
    }
}
