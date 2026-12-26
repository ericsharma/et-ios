import Foundation

/// An agent's own record of a session, as JSONL: Claude Code's is
/// ~/.claude/projects/<dir>/<session>.jsonl on the machine Claude runs on;
/// the other agents' lines are read in AgentTranscripts.swift. Exact text,
/// unlike the screen, which wraps and scrolls away.
public enum Transcript {
    /// One exchange: what the user typed, and Claude's text replies until the
    /// next prompt (thinking left out). `id` is the prompt's entry uuid.
    /// `reply` has only text; the tool calls are in `tools`, in order.
    public struct Turn: Identifiable, Equatable, Sendable {
        public let id: String
        public var prompt: String
        public var reply: String
        public var timestamp: Date?
        public var tools: [ToolCall]
        /// The text and the tool calls in the order they came.
        public var parts: [Part] = []
        /// The agent finished it, or was interrupted.
        public var ended = false

        public init(id: String, prompt: String, reply: String, timestamp: Date? = nil, tools: [ToolCall] = []) {
            self.id = id
            self.prompt = prompt
            self.reply = reply
            self.timestamp = timestamp
            self.tools = tools
        }
    }

    public enum Part: Equatable, Sendable {
        /// `id`: the entry's uuid (`AgentFeed.Ask.id` names one).
        case text(id: String, String)
        /// Calls with no text between them, by their places in `Turn.tools`.
        case tools(Range<Int>)
    }

    /// A tool call in a turn: the tool, its input on one line, and its
    /// output once the result line is there.
    public struct ToolCall: Identifiable, Equatable, Sendable {
        /// The tool_use id (`toolu_…`).
        public let id: String
        public var name: String
        /// The main input (command, file path, pattern…), one line, at most 160 characters.
        public var summary: String
        public var output: String?
        public var isError: Bool

        public init(id: String, name: String, summary: String, output: String? = nil, isError: Bool = false) {
            self.id = id
            self.name = name
            self.summary = summary
            self.output = output
            self.isError = isError
        }
    }

    /// Shell script (POSIX sh, run on the transcript's machine) that prints
    /// the path of the session's transcript, a line with `ET_TRANSCRIPT`,
    /// then the useful lines gzipped and base64'd; `ET_NO_TRANSCRIPT` and
    /// exit 3 if the machine has no such file.
    ///
    /// `sessionId`: Claude's id for the session (the file's name), as the
    /// Logbook knows it; nil if it isn't one (a path or a glob would read
    /// another file). grep keeps only prompts and Claude's text, which cuts
    /// a 5 MB file to ~85 KB; `parse` does the exact filtering.
    public static func fetchScript(sessionId: String, maxLines: Int = 3000) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard !sessionId.isEmpty, sessionId.unicodeScalars.allSatisfy({ $0.isASCII && allowed.contains($0) }) else { return nil }
        return """
        best=; for f in "$HOME"/.claude/projects/*/\(sessionId).jsonl; do [ -f "$f" ] && { best=$f; break; }; done
        [ -n "$best" ] || { echo ET_NO_TRANSCRIPT; exit 3; }
        printf '%s\\nET_TRANSCRIPT\\n' "$best"
        grep -E '"role":"user","content":("|\\[\\{"type":"(text|image)")|"role":"assistant","content":\\[\\{"type":"text"' "$best" \\
          | grep -v '^{"type":"api-request' | grep -v '"isSidechain":true' | tail -n \(maxLines) | gzip -c | base64
        """
    }

    /// The fetch script's output: (transcript path, its JSONL lines).
    public static func decodeFetchOutput(_ output: String) -> (path: String, lines: [String])? {
        guard let marker = output.range(of: "\nET_TRANSCRIPT\n") else { return nil }
        let path = String(output[..<marker.lowerBound]).components(separatedBy: "\n").last ?? ""
        let encoded = String(output[marker.upperBound...])
        guard let gz = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
              let raw = gunzip(gz) else { return nil }
        let text = String(decoding: raw, as: UTF8.self)
        return (path, text.split(separator: "\n").map(String.init))
    }

    /// Where the first of `lines` starts in the file, from `end`, the byte
    /// after the last. The archive decodes a broken byte as U+FFFD (3 bytes),
    /// so near the start of the file the sum can pass `end`: 0 then.
    public static func start(of lines: [String], end: UInt64) -> UInt64 {
        let size = UInt64(lines.reduce(0) { $0 + $1.utf8.count + 1 })
        return end > size ? end - size : 0
    }

    /// The id of the turn `parse(lines:leading: true)` makes for replies
    /// whose prompt is before the first line.
    public static let leadingTurnID = "leading"

    /// Turns from transcript lines, oldest first. Tool calls go into the
    /// turn they belong to, and their results into the calls (by id).
    /// `leading`: the lines start inside a turn (a tail of the file); keep
    /// the replies before the first prompt in a turn with an empty prompt.
    /// `agent`: whose lines (the Logbook's `agent`); nil: as they look.
    public static func parse(lines: [String], leading: Bool = false, agent: String? = nil) -> [Turn] {
        let agent = agent ?? Self.agent(of: lines)
        guard !others.contains(agent) else { return parse(lines: lines, leading: leading, of: agent) }
        var turns: [Turn] = leading ? [Turn(id: leadingTurnID, prompt: "", reply: "")] : []
        /// Tool call id → (turn, index in its tools).
        var calls: [String: (Int, Int)] = [:]
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for line in lines {
            guard let data = line.data(using: .utf8),
                  let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = entry["type"] as? String,
                  entry["isSidechain"] as? Bool != true,
                  entry["isMeta"] as? Bool != true else { continue }
            let date = (entry["timestamp"] as? String).flatMap { iso.date(from: $0) }
            // The owner wrote it while the agent worked: it got it between
            // two steps, and it is stored only here.
            if type == "attachment", let queued = entry["attachment"] as? [String: Any],
               queued["type"] as? String == "queued_command", queued["humanTurn"] as? Bool == true {
                let text = Self.text(of: queued["prompt"])
                if !text.isEmpty { turns.append(Turn(id: entry["uuid"] as? String ?? UUID().uuidString, prompt: text, reply: "", timestamp: date)) }
                continue
            }
            guard let message = entry["message"] as? [String: Any] else { continue }
            if let blocks = message["content"] as? [[String: Any]], !turns.isEmpty {
                let last = turns.count - 1
                for block in blocks {
                    switch block["type"] as? String {
                    case "tool_use" where type == "assistant":
                        guard let id = block["id"] as? String else { continue }
                        let name = block["name"] as? String ?? "tool"
                        calls[id] = (last, turns[last].tools.count)
                        let at = turns[last].tools.count
                        turns[last].tools.append(ToolCall(id: id, name: name, summary: summary(of: block["input"])))
                        if case .tools(let range) = turns[last].parts.last {
                            turns[last].parts[turns[last].parts.count - 1] = .tools(range.lowerBound..<at + 1)
                        } else {
                            turns[last].parts.append(.tools(at..<at + 1))
                        }
                    case "tool_result" where type == "user":
                        guard let id = block["tool_use_id"] as? String, let at = calls[id] else { continue }
                        turns[at.0].tools[at.1].output = resultText(of: block["content"])
                        turns[at.0].tools[at.1].isError = block["is_error"] as? Bool ?? false
                    default:
                        continue
                    }
                }
            }
            if !turns.isEmpty {
                turns[turns.count - 1].ended = type == "assistant" && ["end_turn", "stop_sequence"].contains(message["stop_reason"] as? String)
            }
            let text = Self.text(of: message["content"])
            guard !text.isEmpty else { continue }
            switch type {
            case "user":
                // Slash commands and their output aren't prompts.
                if text.hasPrefix("<command-") || text.hasPrefix("<local-command") || text.hasPrefix("[Request interrupted") {
                    if !turns.isEmpty { turns[turns.count - 1].ended = true }
                    continue
                }
                let id = entry["uuid"] as? String ?? UUID().uuidString
                turns.append(Turn(id: id, prompt: text, reply: "", timestamp: date))
            case "assistant":
                guard !turns.isEmpty else { continue }
                let last = turns.count - 1
                turns[last].reply += (turns[last].reply.isEmpty ? "" : "\n\n") + text
                turns[last].parts.append(.text(id: entry["uuid"] as? String ?? "\(turns[last].id)-\(turns[last].parts.count)", text))
            default:
                continue
            }
        }
        if leading, let first = turns.first, first.reply.isEmpty, first.tools.isEmpty { turns.removeFirst() }
        return turns
    }

    /// Changes when a reader of these turns has something new to draw: a
    /// turn, a part, a tool call that starts or ends, the end of the turn.
    /// The first turn's parts too: they grow when earlier lines load.
    public static func version(of turns: [Turn]) -> [Int] {
        let last = turns.last
        return [turns.count, last?.parts.count ?? 0, last?.tools.count ?? 0, last?.tools.filter { $0.output != nil }.count ?? 0,
                last?.ended == true ? 1 : 0, turns.first?.parts.count ?? 0]
    }

    /// The selected turns as text for a model, newest kept whole: older
    /// replies are shortened in the middle to fit `budget` characters.
    /// `agent`: who replies ("Claude", "Grok"…).
    public static func render(_ turns: [Turn], budget: Int, agent: String = "Agent") -> String {
        func block(_ i: Int, _ turn: Turn, replyLimit: Int) -> String {
            var reply = turn.reply
            if reply.count > replyLimit {
                let half = max(replyLimit / 2, 1)
                reply = reply.prefix(half) + "\n[…]\n" + reply.suffix(half)
            }
            return "### Exchange \(i + 1)\nDeveloper:\n\(turn.prompt)\n\n\(agent):\n\(reply.isEmpty ? "(no reply yet)" : reply)"
        }
        var limit = Int.max
        while true {
            let text = turns.enumerated().map { block($0.offset, $0.element, replyLimit: limit) }.joined(separator: "\n\n")
            if text.count <= budget || limit < 400 { return String(text.suffix(budget)) }
            limit = limit == Int.max ? (turns.map(\.reply.count).max() ?? 0) / 2 : limit / 2
        }
    }

    // MARK: -

    private static func text(of content: Any?) -> String {
        if let string = content as? String { return string.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let blocks = content as? [[String: Any]] else { return "" }
        return blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A tool input as one line: the field that says what it does, else
    /// the first string field.
    static func summary(of input: Any?) -> String {
        guard let input = input as? [String: Any] else { return "" }
        let keys = ["command", "file_path", "path", "pattern", "url", "query", "description", "prompt", "skill"]
        let value = keys.lazy.compactMap { input[$0] as? String }.first
            ?? input.keys.sorted().lazy.compactMap { input[$0] as? String }.first
            ?? ""
        let line = value.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let flat = line.trimmingCharacters(in: .whitespaces)
        return flat.count > 160 ? String(flat.prefix(159)) + "…" : flat
    }

    /// A tool result's text: a string, or the text blocks of a list.
    private static func resultText(of content: Any?) -> String {
        if let string = content as? String { return string }
        guard let blocks = content as? [[String: Any]] else { return "" }
        return blocks.map { block in
            block["type"] as? String == "text" ? block["text"] as? String ?? "" : "[\(block["type"] as? String ?? "item")]"
        }.joined(separator: "\n")
    }

    /// gzip (RFC 1952) → bytes, via Foundation's raw-deflate decoder.
    static func gunzip(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var i = 10
        if flags & 0x04 != 0, bytes.count > i + 2 { i += 2 + Int(bytes[i]) | Int(bytes[i + 1]) << 8 }  // FEXTRA
        if flags & 0x08 != 0 { while i < bytes.count, bytes[i] != 0 { i += 1 }; i += 1 }  // FNAME
        if flags & 0x10 != 0 { while i < bytes.count, bytes[i] != 0 { i += 1 }; i += 1 }  // FCOMMENT
        if flags & 0x02 != 0 { i += 2 }  // FHCRC
        guard i < bytes.count - 8 else { return nil }
        let deflated = Data(bytes[i..<(bytes.count - 8)])
        return try? (deflated as NSData).decompressed(using: .zlib) as Data
    }
}
