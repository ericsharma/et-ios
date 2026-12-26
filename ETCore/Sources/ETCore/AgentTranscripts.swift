import Foundation

/// The transcripts of Codex, Gemini CLI, Grok Build and Antigravity, as etd
/// reads them (crates/etd/src/logbook/{codex,gemini,grok,antigravity}.rs):
/// each line says the same few things, `Event`s, and those make the turns.
/// A turn's id is etd's `Event::id` of its prompt, which "Send to session"
/// names it by: Codex's item id, else the line's time; Gemini's message id;
/// Grok's `_meta.eventId`; Antigravity's `<step_index>@<created_at>`.
extension Transcript {
    /// The agents read here; any other is Claude Code.
    static let others: Set<String> = ["codex", "gemini", "grok", "antigravity"]

    /// The agent whose lines these are, when the Logbook doesn't say:
    /// Claude Code, unless a line has another one's shape.
    public static func agent(of lines: [String]) -> String {
        for line in lines.prefix(200) {
            guard let entry = object(line) else { continue }
            if entry["step_index"] != nil { return "antigravity" }
            if (entry["params"] as? [String: Any])?["update"] != nil { return "grok" }
            if entry["payload"] != nil { return "codex" }
            if entry["message"] != nil || entry["uuid"] != nil { return "claude" }
            if entry["projectHash"] != nil || entry["$set"] != nil { return "gemini" }
            if entry["content"] != nil, ["user", "gemini", "info"].contains(entry["type"] as? String) { return "gemini" }
        }
        return "claude"
    }

    /// What a line says (etd's `jsonl::Event`), thinking left out.
    struct Event {
        enum Kind { case user, assistant, end, compacted }
        enum Said { case prompt, interrupt, command }
        enum Part {
            case text(String)
            case call(ToolCall)
            case result(id: String, output: String, isError: Bool)
        }

        var kind: Kind
        var id: String
        var date: Date?
        var parts: [Part]
        var said = Said.prompt
        /// Put in for the agent to read.
        var meta = false
        /// The agent's turn ends with this message.
        var ended = false
        /// Its text replaces what the message said before (Gemini CLI).
        var rewritten = false

        static func interrupt(_ id: String, _ date: Date?) -> Event {
            Event(kind: .user, id: id, date: date, parts: [], said: .interrupt)
        }
    }

    /// What the next line can say again (etd's `jsonl::Reading`).
    struct Reading {
        /// The last message's id: Gemini CLI writes a message again when there is more in it.
        var last = ""
        var text = ""
        /// Calls already seen; Grok's: the open ones.
        var calls: [String] = []
    }

    /// The turns of `agent`'s lines, as `parse` makes them of Claude's.
    static func parse(lines: [String], leading: Bool, of agent: String) -> [Turn] {
        var reading = Reading()
        let dates = Dates()
        var events: [Event] = []
        for line in lines {
            guard let entry = object(line) else { continue }
            if entry["type"] as? String == "etd-gap" {
                reading = Reading()
                continue
            }
            switch agent {
            case "codex": events += codex(entry, dates)
            case "gemini": events += gemini(entry, &reading, dates)
            case "grok": events += grok(entry, &reading)
            default: events += antigravity(entry, dates)
            }
        }
        return turns(of: events, leading: leading)
    }

    static func turns(of events: [Event], leading: Bool) -> [Turn] {
        var turns: [Turn] = leading ? [Turn(id: leadingTurnID, prompt: "", reply: "")] : []
        /// Tool call id → (turn, index in its tools).
        var calls: [String: (Int, Int)] = [:]
        var used = Set<String>()
        for event in events where !event.meta {
            switch event.kind {
            case .compacted:
                continue
            case .end:
                if !turns.isEmpty { turns[turns.count - 1].ended = true }
                continue
            case .user where event.said != .prompt:
                if !turns.isEmpty { turns[turns.count - 1].ended = true }
                continue
            case .user:
                let prompt = event.parts.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n\n")
                if !prompt.isEmpty {
                    turns.append(Turn(id: event.id.isEmpty ? UUID().uuidString : event.id, prompt: prompt, reply: "", timestamp: event.date))
                }
            case .assistant:
                break
            }
            guard !turns.isEmpty else { continue }
            let last = turns.count - 1
            for part in event.parts {
                switch part {
                case .text(let text) where event.kind == .assistant:
                    if event.rewritten, let at = turns[last].parts.firstIndex(where: { if case .text(event.id, _) = $0 { true } else { false } }) {
                        turns[last].parts[at] = .text(id: event.id, text)
                        continue
                    }
                    let id = event.id.isEmpty || used.contains(event.id) ? "\(turns[last].id)-\(turns[last].parts.count)" : event.id
                    used.insert(id)
                    turns[last].parts.append(.text(id: id, text))
                case .call(let call):
                    let at = turns[last].tools.count
                    calls[call.id] = (last, at)
                    turns[last].tools.append(call)
                    if case .tools(let range) = turns[last].parts.last {
                        turns[last].parts[turns[last].parts.count - 1] = .tools(range.lowerBound..<at + 1)
                    } else {
                        turns[last].parts.append(.tools(at..<at + 1))
                    }
                case .result(let id, let output, let isError):
                    guard let at = calls[id] else { continue }
                    turns[at.0].tools[at.1].output = output
                    turns[at.0].tools[at.1].isError = isError
                case .text:
                    continue
                }
            }
            turns[last].ended = event.ended
        }
        for i in turns.indices {
            turns[i].reply = turns[i].parts.compactMap { if case .text(_, let text) = $0 { text } else { nil } }.joined(separator: "\n\n")
        }
        if leading, let first = turns.first, first.reply.isEmpty, first.tools.isEmpty { turns.removeFirst() }
        return turns
    }

    // MARK: - Codex

    /// `{timestamp, type, payload}`. The owner's prompts are in the
    /// `event_msg` lines (the user's `response_item`s also have what Codex
    /// puts in), replies and tool calls in `response_item`.
    static func codex(_ entry: [String: Any], _ dates: Dates) -> [Event] {
        let type = entry["type"] as? String
        guard ["response_item", "event_msg", "compacted"].contains(type) else { return [] }
        let time = entry["timestamp"] as? String
        let date = time.flatMap(dates.date)
        let payload = entry["payload"] as? [String: Any] ?? [:]
        func field(_ name: String) -> String? { payload[name] as? String }
        let item = payload["item"] as? [String: Any]
        // Few lines have an id of their own; the time is to the millisecond.
        let id = field("id") ?? item?["id"] as? String ?? time ?? ""
        func event(_ kind: Event.Kind, _ parts: [Event.Part]) -> [Event] { [Event(kind: kind, id: id, date: date, parts: parts)] }
        func said(_ kind: Event.Kind, _ text: String?) -> [Event] { textPart(text).map { event(kind, [.text($0)]) } ?? [] }
        func call(_ name: String, _ input: [String: Any]) -> [Event] {
            event(.assistant, [.call(ToolCall(id: field("call_id") ?? field("id") ?? "", name: name, summary: summary(of: input)))])
        }
        if type == "compacted" { return event(.compacted, []) }
        switch field("type") ?? "" {
        // An older and a newer way to write the owner's prompt: never both.
        case "user_message": return said(.user, field("message"))
        case "item_completed" where item?["type"] as? String == "UserMessage": return said(.user, anyText(of: item?["content"]))
        case "task_complete", "turn_complete": return event(.end, [])
        case "turn_aborted" where field("reason") == "interrupted": return [.interrupt(id, date)]
        case "turn_aborted": return event(.end, [])
        case "message" where field("role") == "assistant": return said(.assistant, anyText(of: payload["content"]))
        case "function_call":
            let input = field("arguments").flatMap(object) ?? [:]
            return call(field("name") ?? "tool", codexArguments(input))
        case "custom_tool_call":
            let input = field("input") ?? ""
            return call(field("name") ?? "tool", patched(input).map { ["file_path": $0] } ?? ["command": input])
        case "local_shell_call": return call("shell", codexArguments(payload["action"] as? [String: Any] ?? [:]))
        case "web_search_call": return call("web_search", payload["action"] as? [String: Any] ?? [:])
        case "function_call_output", "custom_tool_call_output":
            let (output, isError) = codexOutput(payload["output"])
            return event(.user, [.result(id: field("call_id") ?? "", output: output, isError: isError)])
        default: return []
        }
    }

    /// A command can be a list, `["bash", "-lc", "ls"]`.
    static func codexArguments(_ input: [String: Any]) -> [String: Any] {
        var input = renamed(input, ["cmd": "command"])
        if let words = input["command"] as? [String] {
            let shell = words.count == 3 && words[1].hasPrefix("-") && words[1].hasSuffix("c")
            input["command"] = shell ? words[2] : words.joined(separator: " ")
        }
        return input
    }

    /// The first file that an `apply_patch` changes.
    static func patched(_ patch: String) -> String? {
        let marks = ["*** Update File: ", "*** Add File: ", "*** Delete File: "]
        guard let line = patch.split(separator: "\n").first(where: { line in marks.contains { line.hasPrefix($0) } }),
              let colon = line.range(of: ": ") else { return nil }
        return line[colon.upperBound...].trimmingCharacters(in: .whitespaces)
    }

    /// What a call gave, and whether it failed: some lines about it,
    /// `Output:`, and the program's own text.
    static func codexOutput(_ output: Any?) -> (String, Bool) {
        var text = anyText(of: (output as? [String: Any])?["content"] ?? output)
        // As older versions wrote it: JSON in the string.
        if let older = object(text), let said = older["output"] as? String,
           let code = ((older["metadata"] as? [String: Any])?["exit_code"] as? NSNumber)?.intValue {
            text = "Exit code: \(code)\nOutput:\n\(said)"
        }
        if refused(text) { return (text, true) }
        let about = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(8).prefix { $0 != "Output:" }
        let codes = about.compactMap { line -> Substring? in
            if line.hasPrefix("Exit code: ") { return line.dropFirst(11) }
            if line.hasPrefix("Process exited with code ") { return line.dropFirst(25) }
            return nil
        }
        let failed = codes.contains { $0.trimmingCharacters(in: .whitespaces) != "0" }
        if let split = text.range(of: "Output:\n"), !text[split.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (String(text[split.upperBound...]), failed)
        }
        return (text, failed)
    }

    // MARK: - Gemini CLI

    /// `{id, timestamp, type, content, toolCalls}`; a message is written again,
    /// with the same id, when its tools have run.
    static func gemini(_ entry: [String: Any], _ reading: inout Reading, _ dates: Dates) -> [Event] {
        let id = entry["id"] as? String ?? ""
        let date = (entry["timestamp"] as? String).flatMap(dates.date)
        let content = entry["content"]
        // One part alone is not in a list.
        let text = (content as? [String: Any])?["text"] as? String ?? anyText(of: content)
        switch entry["type"] as? String {
        case "user":
            // Without a text: the results of tools, which are in `toolCalls`.
            guard let part = textPart(text) else { return [] }
            var event = Event(kind: .user, id: id, date: date, parts: [.text(part)])
            event.meta = ["<session_context>", "<hook_context>"].contains { part.hasPrefix($0) }
            if isCommand(part) { event.said = .command }
            return [event]
        case "info" where text.hasPrefix("Request cancelled"):
            return [.interrupt(id, date)]
        case "gemini":
            return geminiMessage(&reading, id, date, text, entry["toolCalls"] as? [[String: Any]])
        default:
            return []
        }
    }

    /// What is new in a message since it was written the last time.
    static func geminiMessage(_ reading: inout Reading, _ id: String, _ date: Date?, _ text: String, _ calls: [[String: Any]]?) -> [Event] {
        if id.isEmpty || reading.last != id { reading = Reading(last: id) }
        var said: [Event.Part] = [], results: [Event.Part] = []
        var rewritten = false
        if reading.text != text {
            if let part = textPart(text) { said.append(.text(part)) }
            rewritten = !reading.text.isEmpty
            reading.text = text
        }
        func new(_ mark: String) -> Bool {
            guard !reading.calls.contains(mark) else { return false }
            reading.calls.append(mark)
            return true
        }
        for call in calls ?? [] {
            let callID = call["id"] as? String ?? ""
            if new(callID) {
                let input = renamed(call["args"] as? [String: Any] ?? [:], ["dir_path": "path", "absolute_path": "file_path"])
                said.append(.call(ToolCall(id: callID, name: call["name"] as? String ?? "tool", summary: summary(of: input))))
            }
            let isError: Bool
            switch call["status"] as? String {
            case "success": isError = false
            case "cancelled", "error": isError = true
            // It runs, or waits for the owner.
            default: continue
            }
            if new("\(callID) ended") { results.append(.result(id: callID, output: geminiResult(call), isError: isError)) }
        }
        var events: [Event] = []
        if !said.isEmpty {
            var event = Event(kind: .assistant, id: id, date: date, parts: said)
            // No line says that a turn is over. A message with a tool looks
            // like the last one too, until the tool has run.
            event.ended = calls?.isEmpty ?? true
            event.rewritten = rewritten
            events.append(event)
        }
        if !results.isEmpty { events.append(Event(kind: .user, id: id, date: date, parts: results)) }
        return events
    }

    /// `result`: a list of `{functionResponse: {response: {output | error}}}`.
    static func geminiResult(_ call: [String: Any]) -> String {
        let parts = call["result"] as? [[String: Any]] ?? []
        return parts.compactMap { part in
            let response = (part["functionResponse"] as? [String: Any])?["response"] as? [String: Any]
            return response?["error"] as? String ?? response?["output"] as? String ?? part["text"] as? String
        }.joined(separator: "\n")
    }

    /// `/compress`, not a prompt that starts with a path.
    static func isCommand(_ text: String) -> Bool {
        let word = text.split(whereSeparator: \.isWhitespace).first ?? ""
        guard word.hasPrefix("/") else { return false }
        let name = word.dropFirst()
        return !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_:".contains($0)) }
    }

    // MARK: - Grok Build

    /// Agent Client Protocol messages: `{timestamp, params: {update:
    /// {sessionUpdate, …}, _meta: {eventId, …}}}`.
    static func grok(_ entry: [String: Any], _ reading: inout Reading) -> [Event] {
        guard let params = entry["params"] as? [String: Any], let update = params["update"] as? [String: Any] else { return [] }
        let meta = params["_meta"] as? [String: Any]
        let id = meta?["eventId"] as? String ?? ""
        let seconds = ((meta?["agentTimestampMs"] as? NSNumber).map { ($0.doubleValue / 1000).rounded(.down) })
            ?? (entry["timestamp"] as? NSNumber)?.doubleValue
        let date = seconds.map(Date.init(timeIntervalSince1970:))
        func event(_ kind: Event.Kind, _ parts: [Event.Part]) -> [Event] { [Event(kind: kind, id: id, date: date, parts: parts)] }
        let text = textPart((update["content"] as? [String: Any])?["text"] as? String)
        let call = update["toolCallId"] as? String ?? ""
        switch update["sessionUpdate"] as? String ?? "" {
        case "user_message_chunk": return text.map { event(.user, [.text($0)]) } ?? []
        case "agent_message_chunk": return text.map { event(.assistant, [.text($0)]) } ?? []
        case "tool_call":
            let input = renamed(update["rawInput"] as? [String: Any] ?? [:], ["target_file": "file_path", "target_directory": "path"])
            // Open calls only: an update can say twice that one is over.
            reading.calls.append(call)
            return event(.assistant, [.call(ToolCall(id: call, name: update["title"] as? String ?? "tool", summary: summary(of: input)))])
        case "tool_call_update":
            let failed: Bool
            switch update["status"] as? String {
            case "completed": failed = false
            case "failed": failed = true
            default: return []
            }
            guard let open = reading.calls.firstIndex(of: call) else { return [] }
            reading.calls.remove(at: open)
            let blocks = update["content"] as? [[String: Any]] ?? []
            let output = blocks.compactMap { ($0["content"] as? [String: Any])?["text"] as? String }.joined(separator: "\n")
            return event(.user, [.result(id: call, output: output, isError: failed)])
        case "turn_completed":
            reading.calls = []
            return update["stop_reason"] as? String == "cancelled" ? [.interrupt(id, date)] : event(.end, [])
        case "auto_compact_completed":
            return event(.compacted, [])
        default:
            return []
        }
    }

    // MARK: - Antigravity

    /// Its names for what Claude Code has in its tools' input.
    static let antigravityNames = [
        "CommandLine": "command", "AbsolutePath": "file_path", "TargetFile": "file_path", "Path": "path",
        "DirectoryPath": "path", "Query": "query", "Prompt": "prompt",
    ]

    /// A step: `{step_index, type, status, created_at, content, tool_calls}`.
    /// The results of a step's calls are the steps after it, in their order.
    static func antigravity(_ entry: [String: Any], _ dates: Dates) -> [Event] {
        let time = entry["created_at"] as? String
        let date = time.flatMap(dates.date)
        let step = (entry["step_index"] as? NSNumber)?.intValue ?? 0
        // The number alone is in every session.
        let id = "\(step)@\(time ?? "")"
        let content = entry["content"] as? String ?? ""
        switch entry["type"] as? String {
        case "USER_INPUT":
            return textPart(request(content)).map { [Event(kind: .user, id: id, date: date, parts: [.text($0)])] } ?? []
        case "PLANNER_RESPONSE":
            let calls = entry["tool_calls"] as? [[String: Any]] ?? []
            var parts: [Event.Part] = textPart(content).map { [.text($0)] } ?? []
            for (i, call) in calls.enumerated() {
                let input = renamed(decoded(call["args"] as? [String: Any] ?? [:]), antigravityNames)
                parts.append(.call(ToolCall(id: String(step + 1 + i), name: call["name"] as? String ?? "tool", summary: summary(of: input))))
            }
            var event = Event(kind: .assistant, id: id, date: date, parts: parts)
            event.ended = calls.isEmpty
            return [event]
        case "CHECKPOINT":
            return [Event(kind: .compacted, id: id, date: date, parts: [])]
        case "GENERIC":
            // A tool's result.
            let text = (entry["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? content
            let isError = refused(text) || entry["status"] as? String == "ERROR" || text.hasPrefix("Encountered error in step execution")
            return [Event(kind: .user, id: id, date: date, parts: [.result(id: String(step), output: text, isError: isError)])]
        default:
            return []
        }
    }

    /// The owner's words; `agy` adds the time and its settings after them.
    static func request(_ content: String) -> String {
        guard let open = content.range(of: "<USER_REQUEST>") else { return content }
        let rest = content[open.upperBound...]
        return String(rest.range(of: "</USER_REQUEST>").map { rest[..<$0.lowerBound] } ?? rest)
    }

    /// `args`: each value is JSON in a string, `"CommandLine": "\"pwd\""`.
    static func decoded(_ args: [String: Any]) -> [String: Any] {
        args.mapValues { value in
            guard let text = value as? String, let data = text.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { return value }
            return parsed
        }
    }

    // MARK: -

    /// RFC 3339, with or without the fraction of a second.
    final class Dates {
        private let fraction = ISO8601DateFormatter()
        private let whole = ISO8601DateFormatter()

        init() { fraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }

        func date(_ text: String) -> Date? { fraction.date(from: text) ?? whole.date(from: text) }
    }

    static func object(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Trimmed, or nil when there is nothing in it.
    static func textPart(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// A string, or the `text` of each block of a list.
    static func anyText(of content: Any?) -> String {
        if let text = content as? String { return text }
        guard let blocks = content as? [[String: Any]] else { return "" }
        return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// A tool's input with Claude Code's names for its fields (`names`: theirs → Claude's).
    static func renamed(_ input: [String: Any], _ names: [String: String]) -> [String: Any] {
        Dictionary(input.map { (names[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    /// The result says that the owner did not allow the call: the words of
    /// Codex, Gemini CLI, Grok Build and Antigravity for it.
    static func refused(_ result: String) -> Bool {
        let start = result.prefix(200).lowercased()
        return ["rejected by user", "user rejected", "user denied", "user declined", "user cancelled tool"].contains { start.contains($0) }
    }
}
