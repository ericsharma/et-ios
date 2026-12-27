import Foundation

/// A transcript's turns as etd reads them (Vendor/etd's crates/et-transcript,
/// et-link's `LogReader`, docs/TRANSCRIPTS.md): the app reads what it follows
/// with etd's own reader, so a turn has the same id and text on both sides,
/// for every agent etd knows. This mirrors et-link's `LogTurn`, so ETCore and
/// its tests need no EtLink: the app's adapter (EtLinkTurns.swift) copies a
/// `LogTurn` into it, the tests read etd's `turns.json`.
public struct SharedTurn: Equatable, Sendable, Decodable {
    public enum Outcome: String, Equatable, Sendable, Decodable {
        case done, failed
        /// The owner did not allow it.
        case denied
    }

    public enum Content: Equatable, Sendable {
        case text(String)
        /// `outcome` and `output`: nil while it runs.
        case tool(name: String, summary: String, outcome: Outcome?, output: String?)
        /// The owner stopped the agent.
        case interrupted
        /// The conversation goes on from a summary of it.
        case compacted(trigger: String?)
        /// Lines were not recorded here.
        case gap
    }

    public struct Part: Equatable, Sendable, Decodable {
        /// Its own among the transcript's parts: a tool call's id, else `entry`.
        public var id: String
        /// The transcript's name of the line (`ask_id` names it); empty: none.
        public var entry: String
        public var timeMs: UInt64?
        public var content: Content

        public init(id: String, entry: String, timeMs: UInt64? = nil, content: Content) {
            self.id = id
            self.entry = entry
            self.timeMs = timeMs
            self.content = content
        }
    }

    /// The entry of its prompt; "leading" for what comes before the first one.
    public var id: String
    /// The entry the prompt goes on from (Claude Code, Pi).
    public var parent: String?
    public var prompt: String
    /// A background task's note, not the owner's prompt.
    public var note: Bool
    public var timeMs: UInt64?
    public var parts: [Part]
    public var ended: Bool
    public var model: String?
    public var context: UInt64?

    public init(id: String, parent: String? = nil, prompt: String, note: Bool = false, timeMs: UInt64? = nil, parts: [Part] = [],
                ended: Bool = false, model: String? = nil, context: UInt64? = nil) {
        self.id = id
        self.parent = parent
        self.prompt = prompt
        self.note = note
        self.timeMs = timeMs
        self.parts = parts
        self.ended = ended
        self.model = model
        self.context = context
    }

    enum CodingKeys: String, CodingKey {
        case id, parent, prompt, note, timeMs = "time_ms", parts, ended, model, context
    }
}

extension SharedTurn.Part {
    enum CodingKeys: String, CodingKey { case id, entry, timeMs = "time_ms", content }
}

/// As et-link's tests write it: `"interrupted"`, `"gap"`, `{"text": …}`,
/// `{"tool": {…}}`, `{"compacted": {"trigger": …}}`.
extension SharedTurn.Content: Decodable {
    private enum Kind: String, CodingKey { case text, tool, compacted }
    private enum Tool: String, CodingKey { case name, summary, outcome, output }
    private enum Compacted: String, CodingKey { case trigger }

    public init(from decoder: any Decoder) throws {
        if let unit = try? decoder.singleValueContainer().decode(String.self) {
            switch unit {
            case "interrupted": self = .interrupted
            case "gap": self = .gap
            default: throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "part \(unit)"))
            }
            return
        }
        let c = try decoder.container(keyedBy: Kind.self)
        if let text = try c.decodeIfPresent(String.self, forKey: .text) {
            self = .text(text)
        } else if c.contains(.tool) {
            let tool = try c.nestedContainer(keyedBy: Tool.self, forKey: .tool)
            self = .tool(name: try tool.decode(String.self, forKey: .name), summary: try tool.decode(String.self, forKey: .summary),
                         outcome: try tool.decodeIfPresent(SharedTurn.Outcome.self, forKey: .outcome),
                         output: try tool.decodeIfPresent(String.self, forKey: .output))
        } else {
            let compacted = try c.nestedContainer(keyedBy: Compacted.self, forKey: .compacted)
            self = .compacted(trigger: try compacted.decodeIfPresent(String.self, forKey: .trigger))
        }
    }
}

extension Transcript.Turn {
    /// What the Read page, Copilot and Speaker take of etd's turn: its text
    /// in `reply`, its tool calls in `tools`, and in `parts` both, with the
    /// stops, compactions and gaps, in their order.
    public init(_ shared: SharedTurn) {
        self.init(id: shared.id, prompt: shared.prompt, reply: "",
                  timestamp: shared.timeMs.map { Date(timeIntervalSince1970: Double($0) / 1000) })
        var texts: [String] = []
        for part in shared.parts {
            switch part.content {
            case .text(let text):
                texts.append(text)
                parts.append(.text(id: part.id, text))
            case .tool(let name, let summary, let outcome, let output):
                let at = tools.count
                tools.append(Transcript.ToolCall(id: part.id, name: name, summary: summary, output: output,
                                                 isError: outcome == .failed || outcome == .denied))
                if case .tools(let range) = parts.last {
                    parts[parts.count - 1] = .tools(range.lowerBound..<at + 1)
                } else {
                    parts.append(.tools(at..<at + 1))
                }
            case .interrupted: parts.append(.mark(id: part.id, .interrupted, entry: part.entry))
            case .compacted: parts.append(.mark(id: part.id, .compacted, entry: part.entry))
            case .gap: parts.append(.mark(id: part.id, .gap, entry: part.entry))
            }
        }
        reply = texts.joined(separator: "\n\n")
        parent = shared.parent
        note = shared.note
        ended = shared.ended
    }

    /// Something to read: text or a tool call, not only stops, compactions
    /// and gaps. "leading" without it is not shown.
    public var hasContent: Bool { !reply.isEmpty || !tools.isEmpty }
}

/// What a chunk, or another branch, changed: `turns` are there now instead
/// of those from `first` on (et-link's `LogChange`).
public struct TurnChange: Equatable, Sendable {
    public var first: Int
    public var turns: [Transcript.Turn]
    /// The chunk did not go on where the last one ended: the turns before it
    /// are gone (`first` is 0), and it was read as the first one.
    public var reset: Bool
    /// The stored lines are all read.
    public var live: Bool

    public init(first: Int, turns: [Transcript.Turn], reset: Bool = false, live: Bool = false) {
        self.first = first
        self.turns = turns
        self.reset = reset
        self.live = live
    }

    /// `turns` with the change in it.
    public func applied(to turns: [Transcript.Turn]) -> [Transcript.Turn] {
        var all = reset ? [] : turns
        all.replaceSubrange(min(first, all.count)..., with: self.turns)
        return all
    }
}

/// Reads one transcript's chunks into turns, in their order: et-link's
/// `LogReader` in the app (EtLinkTurns.swift), a stand-in in the tests. One
/// reader per follow from a byte; after a lost connection the same one goes
/// on from `nextOffset`. Called off the main actor, one call at a time.
public protocol TurnReader: AnyObject, Sendable {
    func read(offset: UInt64, lines: [String], live: Bool) -> TurnChange
    /// Shows the branch that ends at the entry `leaf` (Pi's `/tree`, etd's
    /// `AgentProcess.leaf`). A leaf that is not in the lines read leaves no
    /// turns: read from farther back, or wait for its line. Agents without
    /// branches change nothing.
    func select(leaf: String) -> TurnChange
    /// Where the lines begin; nil before the first one.
    var startOffset: UInt64? { get }
    /// The byte after the last line.
    var nextOffset: UInt64 { get }
}
